-- Copyright (C) 2018-2020 L-WRT Team
-- Copyright (C) 2021-2025 xiaorouji
-- Copyright (C) 2026 Openwrt-Passwall Organization
-- Copyright (C) 2026 kiddin9

local api = require "luci.kwall.api"
local appname = api.appname
local c_config = api.c_config
local uci, uci_get, uci_set, uci_foreach, uci_save = api.uci, api.uci_get_c, api.uci_set_c, api.uci_foreach_c, api.uci_save_c
local fs = api.fs
local http = require "luci.http"
local util = require "luci.util"
local i18n = require "luci.i18n"
local jsonc = require "luci.jsonc"
local jsonStringify = jsonc.stringify
local jsonParse = jsonc.parse
local luci = luci or {}; luci.sys = luci.sys or require("luci.sys")
local nixio = nixio or require("nixio")

local M = {}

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

local function get_node_short_remark(nid)
	if not nid or nid == "" then return nil end
	local sec = uci_get(nid)
	if not sec then return nil end
	return api.get_node_remarks(sec) or sec.remarks or nid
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
	return (txt:gsub("\27%[[%d;?]*[A-Za-z]", ""))
end

local NEIGHBOR_NFT_MAP = {
	openclash = "OpenClash",
	clashoo = "Clashoo",
	nikki = "Nikki",
	mihomo = "Nikki (Mihomo)",
	homeproxy = "HomeProxy",
	momo = "Momo",
	passwall = "PassWall",
	passwall2 = "PassWall 2",
	shadowsocksr = "SSR-Plus",
	v2raya = "v2rayA",
	dae = "dae",
}

local function is_netdev_up(ifname)
	local fl = api.trim(fs.readfile("/sys/class/net/" .. ifname .. "/flags") or "")
	local n = tonumber(fl)
	return (n ~= nil) and (n % 2 == 1)
end

local function detect_neighbor_proxy_conflict(force_refresh)
	local cache_f = api.TMP_PATH .. "/.neighbor_conflict.json"
	local now_ts = os.time()
	if not force_refresh and fs.access(cache_f) then
		local mt = fs.stat(cache_f, "mtime") or 0
		if mt > 0 and (now_ts - mt) >= 0 and (now_ts - mt) < 15 then
			local cached = jsonParse(fs.readfile(cache_f) or "")
			if type(cached) == "table" then
				return cached.conflict
			end
		end
	end

	local found, seen = {}, {}
	local function add_hit(label)
		if label and not seen[label] then
			seen[label] = true
			found[#found + 1] = label
		end
	end

	local function is_nft_neighbor_table_active(fam, tbl)
		if not fam or not tbl or not fam:match("^[%w_]+$") or not tbl:match("^[%w_%-]+$") then
			return false
		end
		local dump = luci.sys.exec("nft list table " .. fam .. " " .. tbl .. " 2>/dev/null") or ""
		if dump == "" then return false end
		for rl in dump:gmatch("[^\r\n]+") do
			local s = api.trim(rl)
			if s ~= "" and s ~= "}" and not s:find("^#")
				and not s:find("^table%s") and not s:find("^chain%s")
				and not s:find("^set%s") and not s:find("^map%s")
				and not s:find("^type%s") and not s:find("^flags%s")
				and not s:find("^elements%s*=") and not s:find("^auto%-merge")
				and not s:find("^timeout%s") and not s:find("^gc%-interval%s")
				and not s:find("^size%s") and not s:find("^policy%s") then
				if s:find("tproxy", 1, true) or s:find("redirect", 1, true)
					or s:find("dnat", 1, true) or s:find("jump ", 1, true)
					or s:find("goto ", 1, true) or s:find("mark set", 1, true)
					or s:find("queue", 1, true) then
					return true
				end
			end
		end
		return false
	end

	local nft_out = luci.sys.exec("nft list tables 2>/dev/null") or ""
	for line in nft_out:gmatch("[^\r\n]+") do
		local fam, tbl = line:match("^table%s+(%S+)%s+(%S+)")
		if fam and tbl then
			local tlow = tbl:lower()
			if tlow ~= appname and NEIGHBOR_NFT_MAP[tlow] and is_nft_neighbor_table_active(fam, tbl) then
				add_hit(NEIGHBOR_NFT_MAP[tlow])
			end
		end
	end

	-- Detect TUN-only takeover modes (e.g. utun / Meta / nikki / singtun0) that may not create a dedicated nft table name
	if is_netdev_up("utun") or is_netdev_up("Meta") then
		if not seen["OpenClash"] and not seen["Clashoo"] then
			local oc_on = (luci.sys.call("uci -q get openclash.config.enable 2>/dev/null | grep -q '^1$'") == 0)
			local co_on = (luci.sys.call("uci -q get clashoo.config.enable 2>/dev/null | grep -q '^1$'") == 0)
			if co_on and not oc_on then
				add_hit("Clashoo")
			elseif oc_on then
				add_hit("OpenClash")
			end
		end
	end
	if is_netdev_up("nikki") and not seen["Nikki"] and not seen["Nikki (Mihomo)"] then
		add_hit("Nikki")
	end
	if is_netdev_up("singtun0") and not seen["HomeProxy"] then
		add_hit("HomeProxy")
	end

	local conflict = nil
	if #found > 0 then
		local names = table.concat(found, " / ")
		conflict = {
			code = "KW-CONF-CONFLICT",
			plugin = names,
			title = i18n.translatef("Concurrent Transparent Proxy Conflict (%s)", names),
			advice = i18n.translatef("Detected active firewall/TUN hijacking from %s running alongside KWall. Dual transparent proxies cause routing loops, DNS pollution, and connection drops — please stop the other plugin.", names),
		}
	end
	pcall(function()
		fs.mkdirr(api.TMP_PATH)
		fs.writefile(cache_f, jsonStringify({ ts = now_ts, conflict = conflict }))
	end)
	return conflict
end

local function detect_runtime_fault()
	if uci_get("@global[0]", "enabled") ~= "1" then
		return nil
	end
	local mo_f = api.read_mode_override and api.read_mode_override() or nil
	if mo_f and mo_f.active and mo_f.mode == "direct" then
		return nil
	end
	-- Do not report transient states while app.sh is actively starting/reloading
	if luci.sys.call("busybox pgrep -f '/usr/share/kwall/app.sh' >/dev/null 2>&1") == 0 then
		return nil
	end
	local rejected_file = api.TMP_PATH .. "/config_check_rejected"
	if fs.access(rejected_file) then
		local raw_rej = api.trim(fs.readfile(rejected_file) or "")
		local rej_ts_s, rej_msg = raw_rej:match("^(%d+)|(.*)$")
		if not rej_msg then rej_msg = raw_rej end
		rej_msg = api.trim(rej_msg or "")
		local adv = i18n.translate("KWall intercepted an invalid new configuration before stopping the service, keeping your previous healthy proxy session online without interruption. Fix the node/settings or switch outbound node to clear.")
		if rej_msg ~= "" then
			adv = adv .. " (" .. rej_msg:sub(1, 180) .. ")"
		end
		return {
			code = "KW-CFG-REJECTED",
			title = i18n.translate("New Configuration Rejected · Previous Healthy Proxy Preserved"),
			advice = adv,
			ts = tonumber(rej_ts_s) or 0,
		}
	end
	if luci.sys.call("busybox pgrep -af '%s/bin/' 2>/dev/null | grep 'default' | grep -q 'global'" % api.TMP_PATH) == 0 then
		return nil
	end

	if fs.access(api.TMP_PATH .. "/core_emergency_fallback") then
		return {
			code = "KW-SAFE-001",
			title = i18n.translate("Core Crashed Repeatedly · Emergency Direct Network Restored"),
			advice = i18n.translate("KWall automatically bypassed DNS and firewall hijacking after 5 consecutive core crashes so LAN internet stays online. Check logs and click 'Restart Service' to resume proxy."),
		}
	end

	local g_node = uci_get("@global[0]", "node") or ""
	if g_node == "" or (g_node ~= "socks_failover" and not uci_get(g_node)) then
		return {
			code = "KW-NODE-001",
			title = i18n.translate("No Valid Outbound Node Selected"),
			advice = i18n.translate("Select an available proxy node or import a subscription in 'Nodes & Subscriptions'."),
		}
	end

	local nsec = uci_get(g_node) or {}
	local ctype = tostring(nsec.type or ""):lower()
	if ctype == "sing-box" and not api.finded_com("sing-box") then
		return {
			code = "KW-CORE-001",
			title = i18n.translate("Sing-Box Core Binary Missing"),
			advice = i18n.translate("Install sing-box or check Component Binary Paths in 'System & Advanced -> App Update'."),
		}
	end

	local proxy_engine = uci_get("@global_forwarding[0]", "proxy_engine") or "standard"
	if (proxy_engine == "tun_hybrid" or proxy_engine == "tun_full") and not fs.access("/dev/net/tun") then
		return {
			code = "KW-TUN-001",
			title = i18n.translate("TUN Kernel Module (/dev/net/tun) Missing"),
			advice = i18n.translate("Install kmod-tun or switch Transparent Proxy Engine back to Standard Mode in 'Forwarding Settings'."),
		}
	end

	local raw_log_blob = read_tail_text("/tmp/etc/kwall/acl/default/global.log", 6144) .. "\n" .. read_tail_text("/tmp/log/kwall.log", 6144)
	local log_blob = raw_log_blob:lower()
	local nb_conflict = detect_neighbor_proxy_conflict(false)
	if nb_conflict and (log_blob:find("address already in use", 1, true) or log_blob:find("bind: address", 1, true) or log_blob:find("device or resource busy", 1, true)) then
		return nb_conflict
	end
	if log_blob:find("address already in use", 1, true) or log_blob:find("bind: address", 1, true) then
		return {
			code = "KW-NET-001",
			title = i18n.translate("Local Proxy or DNS Port Conflict"),
			advice = i18n.translate("Another service is occupying the listening port. Check External DNS Co-op Mode or local Socks/Mixed port settings."),
		}
	end
	if log_blob:find("decode config", 1, true) or log_blob:find("unknown field", 1, true)
		or log_blob:find("cannot be disabled", 1, true) or log_blob:find("can't contain", 1, true)
		or log_blob:find("校验有误", 1, true) or log_blob:find("failed to start", 1, true)
		or log_blob:find("fatal", 1, true) then
		local last_fatal = nil
		for line in raw_log_blob:gmatch("[^\r\n]+") do
			local ll = line:lower()
			if ll:find("fatal", 1, true) or ll:find("decode config", 1, true) or ll:find("unknown field", 1, true) or ll:find("cannot be disabled", 1, true) then
				last_fatal = api.trim(line:gsub("^.-FATAL%[[^%]]*%]%s*", ""))
			end
		end
		local base_adv = i18n.translate("Check whether the selected node has invalid TLS/transport parameters or install sing-box-extended (>= 1.14.0).")
		if last_fatal and last_fatal ~= "" and #last_fatal <= 160 then
			base_adv = base_adv .. " (" .. last_fatal .. ")"
		end
		return {
			code = "KW-CONF-001",
			title = i18n.translate("Core Rejected Generated Configuration"),
			advice = base_adv,
		}
	end

	local has_tproxy = api.get_cache_var("HAS_TPROXY")
	if proxy_engine == "standard" and has_tproxy == "0" and (uci_get("@global[0]", "udp_node") or "tcp") ~= "nil" then
		return {
			code = "KW-FW-001",
			title = i18n.translate("TProxy Kernel Module Not Detected"),
			advice = i18n.translate("Install kmod-nft-tproxy if transparent UDP forwarding fails."),
		}
	end

	return {
		code = "KW-CORE-002",
		title = i18n.translate("Proxy Core Process Not Running"),
		advice = i18n.translate("Click 'Restart Service' or run 'One-Click Fault Attribution' in Connections & Diagnostics to inspect the cause."),
	}
end

local function probe_sub_rule_lock()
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

local function ensure_normal_dns_mode()
	local has_sb = api.finded_com("sing-box")
	local cur_mode = uci_get("@global[0]", "dns_mode") or ""
	if uci_get("@global[0]", "dns_mode_auto") ~= "0" and cur_mode ~= "tcp" and cur_mode ~= "udp" then
		local target = has_sb and "sing-box" or "tcp"
		if cur_mode ~= target then
			uci_set("@global[0]", "dns_mode", target)
		end
	elseif cur_mode == "sing-box" and not has_sb then
		uci_set("@global[0]", "dns_mode", "tcp")
	end
end

local function persist_uci_without_procd_reload()
	uci:save(c_config)
	uci_save(true, false)
	return api.count_uci_changes(uci)
end

local function trigger_background_service_reload()
	if uci_get("@global[0]", "enabled") == "1" then
		luci.sys.call("(/etc/init.d/kwall restart) </dev/null >/dev/null 2>&1 &")
		return true
	end
	return false
end

local function clash_api_request(method, path, body_tbl, timeout_sec)
	local api_port = api.get_cache_var("CLASH_API_PORT")
	if not api_port or api_port == "" then return nil, 0 end
	local secret_file = api.TMP_PATH .. "/clash_api.secret"
	local secret = fs.access(secret_file) and api.trim(fs.readfile(secret_file) or "") or ""
	local max_t = tonumber(timeout_sec) or 2
	if max_t < 1 then max_t = 1 end
	local args = { string.format("/usr/bin/curl -sS --connect-timeout 1 --max-time %d", math.floor(max_t)) }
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
	if method == "PUT" or method == "PATCH" or method == "DELETE" or (method == "POST" and not body_tbl) then
		local code_s = luci.sys.exec(table.concat(args, " ") .. " -o /dev/null -w '%{http_code}' " .. util.shellquote(url) .. " 2>/dev/null") or ""
		return nil, tonumber(code_s) or 0
	end
	local out = luci.sys.exec(table.concat(args, " ") .. " -w '\n%{http_code}' " .. util.shellquote(url) .. " 2>/dev/null") or ""
	local body, code_s = out:match("^(.*)\n(%d%d%d)%s*$")
	if not code_s then
		return nil, 0
	end
	local code = tonumber(code_s) or 0
	local parsed_body = (body and body ~= "") and jsonParse(body) or nil
	if code >= 200 and code < 300 then
		return parsed_body, code
	end
	local err_msg = (type(parsed_body) == "table" and tostring(parsed_body.message or parsed_body.error or "")) or tostring(body or "")
	return nil, code, err_msg
end

local function build_node_remark_map()
	local map = {
		direct = i18n.translate("Direct Connection"),
		block = i18n.translate("Blackhole (Block)"),
		blackhole = i18n.translate("Blackhole (Block)"),
		["kwl-smart"] = i18n.translate("Smart Optimal"),
		["kwl-live"] = i18n.translate("Global Proxy Node"),
		["kwl-spl-def"] = i18n.translate("Default Outbound"),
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
			map["kwl-fo-" .. nid] = rmk
			map["kwl-live-" .. nid] = rmk
			map["spl-" .. nid] = rmk
			map["ut-" .. nid] = rmk
		end
	end)
	uci_foreach("simple_shunt_rule", function(r)
		local rid = r[".name"]
		if rid then
			map["kwl-rule-" .. rid] = r.remarks or rid
		end
	end)
	local fo_cur = api.get_cache_var("socks_failover")
	if fo_cur and map[fo_cur] then
		map["kwl-smart-ext"] = map[fo_cur]
	end
	return map
end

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

local function ipv6_to_words(ip6)
	ip6 = api.trim(tostring(ip6 or "")):lower():gsub("^%[", ""):gsub("%]$", "")
	if ip6 == "" or not ip6:find(":", 1, true) then return nil end
	local v4_tail = ip6:match(":(%d+%.%d+%.%d+%.%d+)$")
	if v4_tail then
		local u32 = ipv4_to_u32(v4_tail)
		if not u32 then return nil end
		local hi = math.floor(u32 / 65536)
		local lo = u32 % 65536
		ip6 = ip6:gsub(":%d+%.%d+%.%d+%.%d+$", string.format(":%x:%x", hi, lo))
	end
	local left, right = ip6:match("^(.-)::(.-)$")
	local words = {}
	if left ~= nil then
		if ip6:sub(1, -1):gsub("::", "", 1):find("::", 1, true) then return nil end
		local lw, rw = {}, {}
		for w in left:gmatch("[^:]+") do
			local n = tonumber(w, 16)
			if not n or #w > 4 then return nil end
			lw[#lw + 1] = n
		end
		for w in right:gmatch("[^:]+") do
			local n = tonumber(w, 16)
			if not n or #w > 4 then return nil end
			rw[#rw + 1] = n
		end
		local zeros = 8 - (#lw + #rw)
		if zeros < 1 then return nil end
		for _, v in ipairs(lw) do words[#words + 1] = v end
		for _ = 1, zeros do words[#words + 1] = 0 end
		for _, v in ipairs(rw) do words[#words + 1] = v end
	else
		for w in ip6:gmatch("[^:]+") do
			local n = tonumber(w, 16)
			if not n or #w > 4 then return nil end
			words[#words + 1] = n
		end
	end
	return (#words == 8) and words or nil
end

local function ipv6_in_cidr(ip_words, cidr_str)
	if not ip_words or not cidr_str then return false end
	local net_ip, pfx = tostring(cidr_str):match("^([^/]+)/(%d+)$")
	local bits = 128
	if net_ip then
		bits = tonumber(pfx)
		if not bits or bits < 0 or bits > 128 then return false end
	else
		net_ip = tostring(cidr_str)
	end
	local net_words = ipv6_to_words(net_ip)
	if not net_words then return false end
	local full = math.floor(bits / 16)
	for i = 1, full do
		if ip_words[i] ~= net_words[i] then return false end
	end
	local rem = bits % 16
	if rem > 0 then
		local div = 2 ^ (16 - rem)
		if math.floor(ip_words[full + 1] / div) ~= math.floor(net_words[full + 1] / div) then
			return false
		end
	end
	return true
end

local function ipv6_words_to_hex(w)
	return string.format("%04x%04x%04x%04x%04x%04x%04x%04x", w[1], w[2], w[3], w[4], w[5], w[6], w[7], w[8])
end

local function merge_sorted_intervals(iv)
	if #iv <= 1 then return iv end
	table.sort(iv, function(a, b)
		if a[1] ~= b[1] then return a[1] < b[1] end
		return a[2] < b[2]
	end)
	local merged = { iv[1] }
	for i = 2, #iv do
		local cur = iv[i]
		local top = merged[#merged]
		if cur[1] <= top[2] then
			if cur[2] > top[2] then top[2] = cur[2] end
		else
			merged[#merged + 1] = cur
		end
	end
	return merged
end

local _chn4_intervals, _chn4_path, _chn4_mtime = nil, nil, nil
local function _get_chnroute_intervals()
	local chn_file = fs.access("/etc/kwall/rules/chnroute") and "/etc/kwall/rules/chnroute" or "/usr/share/kwall/rules/chnroute"
	local mt = fs.access(chn_file) and (tonumber(fs.stat(chn_file, "mtime") or 0) or 0) or -1
	if _chn4_intervals and _chn4_path == chn_file and _chn4_mtime == mt then return _chn4_intervals end
	local iv = {}
	if fs.access(chn_file) then
		for line in io.lines(chn_file) do
			local c = api.trim((line or ""):gsub("#.*$", ""))
			if c ~= "" then
				local net_ip, pfx = c:match("^([%d%.]+)/(%d+)$")
				local net_u32 = ipv4_to_u32(net_ip or c)
				local bits = net_ip and tonumber(pfx) or 32
				if net_u32 and bits and bits >= 0 and bits <= 32 then
					local span = (bits == 0) and 4294967296 or (2 ^ (32 - bits))
					local lo = math.floor(net_u32 / span) * span
					iv[#iv + 1] = { lo, lo + span - 1 }
				end
			end
		end
		iv = merge_sorted_intervals(iv)
	end
	_chn4_intervals, _chn4_path, _chn4_mtime = iv, chn_file, mt
	return iv
end

local _chn6_intervals, _chn6_path, _chn6_mtime = nil, nil, nil
local function _get_chnroute6_intervals()
	local chn6_file = fs.access("/etc/kwall/rules/chnroute6") and "/etc/kwall/rules/chnroute6" or "/usr/share/kwall/rules/chnroute6"
	local mt = fs.access(chn6_file) and (tonumber(fs.stat(chn6_file, "mtime") or 0) or 0) or -1
	if _chn6_intervals and _chn6_path == chn6_file and _chn6_mtime == mt then return _chn6_intervals end
	local iv = {}
	if fs.access(chn6_file) then
		for line in io.lines(chn6_file) do
			local c = api.trim((line or ""):gsub("#.*$", ""))
			if c ~= "" then
				local net_ip, pfx = c:match("^([^/]+)/(%d+)$")
				local nw = ipv6_to_words(net_ip or c)
				local bits = net_ip and tonumber(pfx) or 128
				if nw and bits and bits >= 0 and bits <= 128 then
					local lo_w, hi_w = {}, {}
					for i = 1, 8 do
						if i * 16 <= bits then
							lo_w[i], hi_w[i] = nw[i], nw[i]
						elseif (i - 1) * 16 >= bits then
							lo_w[i], hi_w[i] = 0, 65535
						else
							local rem = bits - (i - 1) * 16
							local span = 2 ^ (16 - rem)
							local lo = math.floor(nw[i] / span) * span
							lo_w[i], hi_w[i] = lo, lo + span - 1
						end
					end
					iv[#iv + 1] = { ipv6_words_to_hex(lo_w), ipv6_words_to_hex(hi_w) }
				end
			end
		end
		iv = merge_sorted_intervals(iv)
	end
	_chn6_intervals, _chn6_path, _chn6_mtime = iv, chn6_file, mt
	return iv
end

local function is_ip_in_chnroute(ip_or_u32)
	local u32 = (type(ip_or_u32) == "number") and ip_or_u32 or ipv4_to_u32(ip_or_u32)
	if not u32 then
		local w6 = (type(ip_or_u32) == "string" and ip_or_u32:find(":", 1, true)) and ipv6_to_words(ip_or_u32) or nil
		if not w6 then return false end
		local target6 = ipv6_words_to_hex(w6)
		local iv6 = _get_chnroute6_intervals()
		local lo, hi = 1, #iv6
		while lo <= hi do
			local mid = math.floor((lo + hi) / 2)
			local seg = iv6[mid]
			if target6 < seg[1] then
				hi = mid - 1
			elseif target6 > seg[2] then
				lo = mid + 1
			else
				return true
			end
		end
		return false
	end
	local iv = _get_chnroute_intervals()
	local lo, hi = 1, #iv
	while lo <= hi do
		local mid = math.floor((lo + hi) / 2)
		local seg = iv[mid]
		if u32 < seg[1] then
			hi = mid - 1
		elseif u32 > seg[2] then
			lo = mid + 1
		else
			return true
		end
	end
	return false
end

local BUILTIN_GEOSITE_HINTS = {
	["geosite/category-ads-all"] = { "doubleclick.net", "googlesyndication.com", "googleadservices.com", "adservice.google.com", "admob.com", "app-measurement.com", "pos.baidu.com", "cpro.baidustatic.com", "hm.baidu.com", "e.qq.com", "gdt.qq.com", "ad.xiaomi.com", "mistat.xiaomi.com", "ads.tiktok.com", "pangolin-sdk-toutiao.com", "tanx.com", "umeng.com" },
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

local function ip_matches_cidr_list(ip_str, cidr_list)
	if not ip_str or ip_str == "" or not cidr_list or #cidr_list == 0 then return nil end
	local u32 = ipv4_to_u32(ip_str)
	local w6 = (not u32) and ipv6_to_words(ip_str) or nil
	if not u32 and not w6 then return nil end
	for _, c in ipairs(cidr_list) do
		if u32 and not c:find(":", 1, true) then
			if ipv4_in_cidr(u32, c) then return c end
		elseif w6 and c:find(":", 1, true) then
			if ipv6_in_cidr(w6, c) then return c end
		end
	end
	return nil
end

local function domain_matches_token_list(host, tok_list, cache_basename)
	if not host or host == "" or not tok_list or #tok_list == 0 then return nil end
	local hlow = host:lower()
	local geosite_tags = {}
	for _, raw in ipairs(tok_list) do
		local raw_t = api.trim(tostring(raw or ""))
		if raw_t ~= "" then
			if raw_t:find("^regexp:") then
				local re_pat = api.trim(raw_t:sub(8))
				local ok, m = pcall(function() return hlow:find(re_pat) ~= nil end)
				if ok and m then return raw_t end
			else
				local line = raw_t:lower()
				if line:find("^geosite[/:]") then
					geosite_tags[#geosite_tags + 1] = "geosite/" .. api.trim(line:sub(9))
				elseif line:find("^full:") then
					if hlow == api.trim(line:sub(6)) then return raw_t end
				elseif line:find("^keyword:") then
					local kw = api.trim(line:sub(9))
					if kw ~= "" and hlow:find(kw, 1, true) then return raw_t end
				else
					local std = api.get_std_domain(line:gsub("^domain:", ""):gsub("^%*%.", ""))
					if std ~= "" and domain_matches_suffix(hlow, std) then
						return std
					end
				end
			end
		end
	end
	if #geosite_tags > 0 then
		for _, rs in ipairs(geosite_tags) do
			local hints = BUILTIN_GEOSITE_HINTS[rs]
			if hints then
				for _, sfx in ipairs(hints) do
					if domain_matches_suffix(hlow, sfx) then return rs end
				end
			end
			if rs == "geosite/cn" or rs == "geosite/geolocation-cn" then
				if hlow:match("%.cn$") then return rs end
			end
		end
		if cache_basename then
			local compiled_f = api.CACHE_PATH .. "/user_rules/" .. cache_basename
			if fs.access(compiled_f) then
				for line in io.lines(compiled_f) do
					local std = api.trim(line or ""):lower()
					if std ~= "" and domain_matches_suffix(hlow, std) then
						return geosite_tags[1]
					end
				end
			end
		end
	end
	return nil
end

local function domain_in_list_file(host, filepath)
	if not host or host == "" or not fs.access(filepath) then return false end
	local toks = {}
	for raw in io.lines(filepath) do
		local line = api.trim((raw or ""):gsub("#.*$", ""))
		if line ~= "" then toks[#toks + 1] = line end
	end
	local bname = filepath:match("/etc/[^/]+/rules/([^/]+)$")
	return domain_matches_token_list(host, toks, bname) ~= nil
end

local function match_custom_rule_lists(clean_target, is_ip_target, resolved_ips, opts)
	opts = opts or {}
	local ok_su, simple_util = pcall(require, "luci.kwall.util_simple_shunt")
	if not ok_su or not simple_util or not simple_util.load_custom_rule_lists then
		return nil
	end
	local is_rh = (opts.is_returnhome ~= nil) and opts.is_returnhome or api.is_returnhome_mode()
	local use_blk = (opts.use_block ~= false)
	local use_dir = (opts.use_direct ~= false)
	local use_prx = (opts.use_proxy ~= false)
	local phase = opts.phase or "all"
	local crl = simple_util.load_custom_rule_lists(is_rh)

	local ip_cands = {}
	if is_ip_target and clean_target and clean_target ~= "" then
		ip_cands[1] = clean_target
	elseif type(resolved_ips) == "table" then
		for _, rip in ipairs(resolved_ips) do
			if rip and rip ~= "" and not rip:find("^198%.18%.") and not rip:find("^198%.19%.") then
				ip_cands[#ip_cands + 1] = rip
			end
		end
	end

	local function check_ips(cidr_list)
		for _, cand in ipairs(ip_cands) do
			local hit = ip_matches_cidr_list(cand, cidr_list)
			if hit then return hit end
		end
		return nil
	end

	if phase == "block" or phase == "pre_shunt" or phase == "all" then
		if use_blk and crl.has_block then
			if not is_ip_target then
				local dh = domain_matches_token_list(clean_target, crl.block_domains, "block_host")
				if dh then return { rule = "block_host", detail = dh, verdict = "block" } end
			end
			local ih = check_ips(crl.block_ips)
			if ih then return { rule = "block_ip", detail = ih, verdict = "block" } end
		end
		if phase == "block" then return nil end
	end

	if phase == "pre_shunt" or phase == "all" then
		if use_prx and use_dir and crl.has_promoted_proxy and not is_ip_target then
			local ph = domain_matches_token_list(clean_target, crl.promoted_proxy_domains, nil)
			if ph then return { rule = "proxy_host", detail = ph, verdict = "proxy" } end
		end
		if use_dir and crl.has_direct then
			if not is_ip_target then
				local dh = domain_matches_token_list(clean_target, crl.direct_domains, "direct_host")
				if dh then return { rule = "direct_host", detail = dh, verdict = "direct" } end
			end
			local ih = check_ips(crl.direct_ips)
			if ih then return { rule = "direct_ip", detail = ih, verdict = "direct" } end
		end
		if use_prx and crl.has_user_proxy then
			if not is_ip_target then
				local uh = domain_matches_token_list(clean_target, crl.user_proxy_domains, "proxy_host")
				if uh then return { rule = "proxy_host", detail = uh, verdict = "proxy" } end
			end
			local ih = check_ips(crl.user_proxy_ips)
			if ih then return { rule = "proxy_ip", detail = ih, verdict = "proxy" } end
		end
	end

	if phase == "post_shunt" or phase == "all" then
		if use_prx and crl.has_stock_proxy then
			if not is_ip_target then
				local sh = domain_matches_token_list(clean_target, crl.stock_proxy_domains, "proxy_host")
				if sh then return { rule = "proxy_host", detail = sh, verdict = "proxy" } end
			end
			local ih = check_ips(crl.stock_proxy_ips)
			if ih then return { rule = "proxy_ip", detail = ih, verdict = "proxy" } end
		end
	end

	return nil
end

local function match_simple_rule_for_target(r, host, ip_u32, raw_ip_str, skip_deferred_geoip)
	local function to_arr(v)
		if type(v) == "table" then return v end
		if type(v) == "string" and v ~= "" then
			local out = {}
			for tok in v:gmatch("[^\r\n,%s]+") do
				if tok ~= "" then out[#out + 1] = tok end
			end
			return out
		end
		return {}
	end
	local matched, reason = false, nil
	local function check_geosite_tag(hlow, rs)
		rs = rs:lower():gsub("^geosite:", "geosite/")
		local hints = BUILTIN_GEOSITE_HINTS[rs]
		if hints then
			for _, sfx in ipairs(hints) do
				if domain_matches_suffix(hlow, sfx) then
					return true, rs
				end
			end
		end
		if rs == "geosite/cn" or rs == "geosite/geolocation-cn" then
			if hlow:match("%.cn$") or domain_in_list_file(hlow, "/usr/share/kwall/rules/chnlist") then
				return true, rs
			end
		elseif rs == "geosite/gfw" or rs == "geosite/geolocation-!cn" then
			if domain_in_list_file(hlow, "/usr/share/kwall/rules/gfwlist") then
				return true, rs
			end
		end
		return false, nil
	end
	if host and host ~= "" then
		local hlow = host:lower()
		for _, d in ipairs(to_arr(r.domains)) do
			local line = api.trim((d or ""):gsub("#.*$", ""))
			if line ~= "" then
				if line:lower():find("^geosite[/:]") then
					local ok_g, rs_g = check_geosite_tag(hlow, line)
					if ok_g then matched, reason = true, rs_g; break end
				elseif line:find("^full:") then
					if hlow == api.trim(line:sub(6)):lower() then matched, reason = true, "domain: " .. line; break end
				elseif line:find("^keyword:") then
					local kw = api.trim(line:sub(9)):lower()
					if kw ~= "" and hlow:find(kw, 1, true) then matched, reason = true, "keyword: " .. kw; break end
				elseif line:find("^regexp:") then
					local re_pat = api.trim(line:sub(8))
					local ok, m = pcall(function() return hlow:find(re_pat) ~= nil end)
					if ok and m then matched, reason = true, "regexp: " .. re_pat; break end
				elseif not line:find("^rule%-set:") then
					local std = api.get_std_domain(line:gsub("^domain:", ""))
					if std ~= "" and domain_matches_suffix(hlow, std) then
						matched, reason = true, "domain: " .. std
						break
					end
				end
			end
		end
		if not matched then
			for _, rs in ipairs(to_arr(r.rule_sets)) do
				local ok_g, rs_g = check_geosite_tag(hlow, rs)
				if ok_g then matched, reason = true, rs_g; break end
			end
		end
	end
	local ip6_words = (not ip_u32 and raw_ip_str and raw_ip_str:find(":", 1, true)) and ipv6_to_words(raw_ip_str) or nil
	if not matched and (ip_u32 or ip6_words) then
		for _, c in ipairs(to_arr(r.ip_cidrs)) do
			local line = api.trim((c or ""):gsub("#.*$", ""))
			if line ~= "" and not line:find("^rule%-set:") then
				local llow = line:lower()
				if llow == "geoip:cn" or llow == "geoip/cn" then
					if not skip_deferred_geoip and is_ip_in_chnroute(ip_u32 or raw_ip_str) then
						matched, reason = true, "geoip/cn"; break
					end
				elseif llow == "geoip:private" or llow == "geoip/private" then
					if (ip_u32 and (ipv4_in_cidr(ip_u32, "10.0.0.0/8") or ipv4_in_cidr(ip_u32, "172.16.0.0/12") or ipv4_in_cidr(ip_u32, "192.168.0.0/16") or ipv4_in_cidr(ip_u32, "127.0.0.0/8") or ipv4_in_cidr(ip_u32, "100.64.0.0/10")))
						or (ip6_words and (ipv6_in_cidr(ip6_words, "fc00::/7") or ipv6_in_cidr(ip6_words, "fe80::/10") or ipv6_in_cidr(ip6_words, "::1/128"))) then
						matched, reason = true, "geoip/private"; break
					end
				elseif not llow:find("^geoip") then
					if ip_u32 and not line:find(":", 1, true) and ipv4_in_cidr(ip_u32, line) then
						matched, reason = true, "ip: " .. line; break
					elseif ip6_words and line:find(":", 1, true) and ipv6_in_cidr(ip6_words, line) then
						matched, reason = true, "ip6: " .. line; break
					end
				end
			end
		end
		if not matched and not skip_deferred_geoip then
			for _, rs in ipairs(to_arr(r.rule_sets)) do
				local rlow = rs:lower():gsub("^geoip:", "geoip/")
				if rlow == "geoip/cn" and is_ip_in_chnroute(ip_u32 or raw_ip_str) then
					matched, reason = true, "geoip/cn"; break
				end
			end
		end
	end
	if r.invert == "1" then
		if matched then
			return false, nil
		end
		return true, "invert (!match)"
	end
	return matched, reason
end

M.http_write_json = http_write_json
M.http_write_json_ok = http_write_json_ok
M.http_write_json_error = http_write_json_error
M.get_node_short_remark = get_node_short_remark
M.read_tail_text = read_tail_text
M.detect_neighbor_proxy_conflict = detect_neighbor_proxy_conflict
M.detect_runtime_fault = detect_runtime_fault
M.probe_sub_rule_lock = probe_sub_rule_lock
M.ensure_normal_dns_mode = ensure_normal_dns_mode
M.persist_uci_without_procd_reload = persist_uci_without_procd_reload
M.trigger_background_service_reload = trigger_background_service_reload
M.clash_api_request = clash_api_request
M.build_node_remark_map = build_node_remark_map
local function clean_org_label(s)
	if type(s) ~= "string" then return "" end
	local v = api.trim(s)
	if v == "" then return "" end
	for _, pat in ipairs({
		"[,%.]?%s+[Ii][Nn][Cc]%.?$", "[,%.]?%s+[Ll][Ll][Cc]%.?$", "[,%.]?%s+[Ll][Tt][Dd]%.?$",
		"[,%.]?%s+[Ll][Ii][Mm][Ii][Tt][Ee][Dd]%.?$", "[,%.]?%s+[Cc][Oo][Rr][Pp][Oo][Rr][Aa][Tt][Ii][Oo][Nn]%.?$",
		"[,%.]?%s+[Cc][Oo][Rr][Pp]%.?$", "[,%.]?%s+[Gg][Mm][Bb][Hh]%.?$", "[,%.]?%s+[Pp][Tt][Ee]%.?$",
		"[,%.]?%s+[Pp][Ll][Cc]%.?$", "[,%.]?%s+[Cc][Oo]%.?$"
	}) do
		v = v:gsub(pat, "")
	end
	return api.trim(v:gsub("[,%.%s]+$", ""))
end

M.clean_org_label = clean_org_label
M.ipv4_to_u32 = ipv4_to_u32
M.ipv4_in_cidr = ipv4_in_cidr
M.ipv6_to_words = ipv6_to_words
M.ipv6_in_cidr = ipv6_in_cidr
M.is_ip_in_chnroute = is_ip_in_chnroute
M.domain_in_list_file = domain_in_list_file
M.match_custom_rule_lists = match_custom_rule_lists
M.match_simple_rule_for_target = match_simple_rule_for_target

return M
