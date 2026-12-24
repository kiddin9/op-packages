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
	return txt
end

local function detect_runtime_fault()
	if uci_get("@global[0]", "enabled") ~= "1" then
		return nil
	end
	-- Do not report transient states while app.sh is actively starting/reloading
	if luci.sys.call("busybox pgrep -f '/usr/share/kwall/app.sh' >/dev/null 2>&1") == 0 then
		return nil
	end
	if luci.sys.call("busybox pgrep -af '%s/bin/' 2>/dev/null | grep 'default' | grep -q 'global'" % api.TMP_PATH) == 0 then
		return nil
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
	if method == "PUT" or method == "DELETE" or (method == "POST" and not body_tbl) then
		local code_s = luci.sys.exec(table.concat(args, " ") .. " -o /dev/null -w '%{http_code}' " .. util.shellquote(url) .. " 2>/dev/null") or ""
		return nil, tonumber(code_s) or 0
	end
	local out = luci.sys.exec(table.concat(args, " ") .. " -w '\n%{http_code}' " .. util.shellquote(url) .. " 2>/dev/null") or ""
	local body, code_s = out:match("^(.*)\n(%d%d%d)%s*$")
	if not code_s then
		return nil, 0
	end
	local code = tonumber(code_s) or 0
	if code >= 200 and code < 300 then
		return (body and body ~= "" and jsonParse(body) or nil), code
	end
	return nil, code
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

local function is_ip_in_chnroute(ip_or_u32)
	local u32 = (type(ip_or_u32) == "number") and ip_or_u32 or ipv4_to_u32(ip_or_u32)
	if not u32 then return false end
	local chn_file = "/usr/share/kwall/rules/chnroute"
	if not fs.access(chn_file) then return false end
	for line in io.lines(chn_file) do
		local c = api.trim((line or ""):gsub("#.*$", ""))
		if c ~= "" and ipv4_in_cidr(u32, c) then
			return true
		end
	end
	return false
end

local BUILTIN_GEOSITE_HINTS = {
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

local function domain_in_list_file(host, filepath)
	if not host or host == "" or not fs.access(filepath) then return false end
	local hlow = host:lower()
	for raw in io.lines(filepath) do
		local line = api.trim((raw or ""):gsub("#.*$", "")):lower()
		if line ~= "" and not line:find("^geosite") then
			if line:find("^full:") then
				if hlow == api.trim(line:sub(6)) then return true end
			else
				line = line:gsub("^domain:", "")
				local std = api.get_std_domain(line)
				if std ~= "" and domain_matches_suffix(hlow, std) then
					return true
				end
			end
		end
	end
	return false
end

local function match_simple_rule_for_target(r, host, ip_u32)
	local function to_arr(v)
		if type(v) == "table" then return v end
		if type(v) == "string" and v ~= "" then return api.split(v, " ") end
		return {}
	end
	if host and host ~= "" then
		local hlow = host:lower()
		for _, d in ipairs(to_arr(r.domains)) do
			local line = api.trim((d or ""):gsub("#.*$", ""))
			if line ~= "" then
				if line:find("^full:") then
					if hlow == api.trim(line:sub(6)):lower() then return true, "domain: " .. line end
				elseif line:find("^keyword:") then
					local kw = api.trim(line:sub(9)):lower()
					if kw ~= "" and hlow:find(kw, 1, true) then return true, "keyword: " .. kw end
				elseif line:find("^regexp:") then
					local re_pat = api.trim(line:sub(8))
					local ok, m = pcall(function() return hlow:find(re_pat) ~= nil end)
					if ok and m then return true, "regexp: " .. re_pat end
				elseif not line:find("^geosite") and not line:find("^rule%-set:") then
					local std = api.get_std_domain(line:gsub("^domain:", ""))
					if std ~= "" and domain_matches_suffix(hlow, std) then
						return true, "domain: " .. std
					end
				end
			end
		end
		for _, rs in ipairs(to_arr(r.rule_sets)) do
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
		end
	end
	if ip_u32 then
		for _, c in ipairs(to_arr(r.ip_cidrs)) do
			local line = api.trim((c or ""):gsub("#.*$", ""))
			if line ~= "" and not line:find("^geoip") and not line:find("^rule%-set:") then
				if ipv4_in_cidr(ip_u32, line) then
					return true, "ip: " .. line
				end
			end
		end
		for _, rs in ipairs(to_arr(r.rule_sets)) do
			if rs == "geoip/cn" and is_ip_in_chnroute(ip_u32) then
				return true, "geoip/cn"
			end
		end
	end
	return false, nil
end

M.http_write_json = http_write_json
M.http_write_json_ok = http_write_json_ok
M.http_write_json_error = http_write_json_error
M.get_node_short_remark = get_node_short_remark
M.read_tail_text = read_tail_text
M.detect_runtime_fault = detect_runtime_fault
M.probe_sub_rule_lock = probe_sub_rule_lock
M.ensure_normal_dns_mode = ensure_normal_dns_mode
M.persist_uci_without_procd_reload = persist_uci_without_procd_reload
M.trigger_background_service_reload = trigger_background_service_reload
M.clash_api_request = clash_api_request
M.build_node_remark_map = build_node_remark_map
M.ipv4_to_u32 = ipv4_to_u32
M.ipv4_in_cidr = ipv4_in_cidr
M.is_ip_in_chnroute = is_ip_in_chnroute
M.BUILTIN_GEOSITE_HINTS = BUILTIN_GEOSITE_HINTS
M.domain_matches_suffix = domain_matches_suffix
M.domain_in_list_file = domain_in_list_file
M.match_simple_rule_for_target = match_simple_rule_for_target

return M
