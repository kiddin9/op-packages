#!/usr/bin/lua

local action = arg[1]
local api = require "luci.kwall.api"
local sys = api.sys
local uci = api.uci
local jsonc = api.jsonc

local CONFIG = api.s_config
local CONFIG_PATH = api.S_TMP_PATH
local LOG_APP_FILE = "/tmp/log/" .. CONFIG .. ".log"
local TMP_BIN_PATH = CONFIG_PATH .. "/bin"
local MANIFEST_FILE = CONFIG_PATH .. "/instances.tsv"
local require_dir = "luci.kwall."

local function log(...)
	local f, err = io.open(LOG_APP_FILE, "a")
	if f and err == nil then
		local str = os.date("%Y-%m-%d %H:%M:%S: ") .. table.concat({...}, " ")
		f:write(str .. "\n")
		f:close()
	end
end

local function cmd(c)
	sys.call(c)
end

local function stage_bin(s, d)
	if not s or s == "" then return nil end
	local dst = TMP_BIN_PATH .. "/" .. d
	cmd(string.format("ln -sf %s %s 2>/dev/null", api.util.shellquote(s), api.util.shellquote(dst)))
	return dst
end

-- One-time cleanup of legacy static /etc/config/firewall kwall_server_* rules (zero uci commit when already clean)
local function cleanup_legacy_uci_firewall_rules()
	local to_delete = {}
	uci:foreach("firewall", "rule", function(rule)
		local name = rule[".name"]
		if name and name:find(CONFIG, 1, true) == 1 then
			table.insert(to_delete, name)
		end
	end)
	if #to_delete > 0 then
		for _, name in ipairs(to_delete) do
			uci:delete("firewall", name)
		end
		api.uci_save(uci, "firewall", true, true)
		return true
	end
	return false
end

local function sanitize_zone(z)
	z = api.trim(tostring(z or ""))
	if z == "" then return "wan" end
	if z == "*" then return "*" end
	if z:match("^[A-Za-z0-9_%-]+$") then return z end
	return "wan"
end

local function stop_processes()
	cmd(string.format("/bin/busybox pgrep -f '^%s/' | xargs -r kill -9 >/dev/null 2>&1", TMP_BIN_PATH))
	cmd(string.format("busybox pgrep -af %s | awk '!/server_app\\.lua/{print $1}' | xargs -r kill -9 >/dev/null 2>&1", api.util.shellquote(CONFIG_PATH .. "/")))
end

-- Prepare configs & TSV manifest for procd multi-instance supervisor (zero /etc/config/firewall writes)
local function prepare()
	cleanup_legacy_uci_firewall_rules()
	local enabled = tonumber(api.uci_get_s("global", "enable") or api.uci_get_s("@global[0]", "enable") or 0)
	if enabled == nil or enabled == 0 then
		api.remove(MANIFEST_FILE)
		return
	end

	cmd(string.format("mkdir -p %s %s /tmp/log", api.util.shellquote(CONFIG_PATH), api.util.shellquote(TMP_BIN_PATH)))
	cmd(string.format("touch %s", api.util.shellquote(LOG_APP_FILE)))

	local rows = {}
	api.uci_foreach_s("server", function(server)
		local id = tostring(server[".name"] or "")
		if not id:match("^[A-Za-z0-9_%-]+$") then return end
		if tonumber(server.enable or 0) ~= 1 then return end

		local log_path = (server.log == "1") and (CONFIG_PATH .. "/" .. id .. ".log") or ""
		local remarks = server.remarks or id
		local port = tonumber(server.port)
		local config = {}
		local config_file = CONFIG_PATH .. "/" .. id .. ".json"
		local stype = server.type or ""
		local bin_dst, subcmd = nil, nil

		if stype == "sing-box" or stype == "Hysteria2" then
			local sb_ok, sb_ver = api.check_singbox_version()
			if not sb_ok then
				log(string.format("错误：%s 启动失败 — 当前 Sing-Box 版本 (%s) 低于最低支持基线 %s+，请升级 Sing-Box 核心！", remarks, (sb_ver ~= "" and sb_ver or "未知"), api.SINGBOX_MIN_VERSION))
				return
			end
			if stype == "Hysteria2" then
				server.type = "sing-box"
				server.protocol = "hysteria2"
				server.tls = "1"
			end
			if server.custom == "1" and server.config_str then
				local ok_p, parsed_cfg = pcall(jsonc.parse, api.base64Decode(server.config_str) or "")
				config = ok_p and parsed_cfg or nil
				if _G.type(config) == "table" and log_path ~= "" then
					if _G.type(config.log) ~= "table" then config.log = {} end
					config.log.timestamp = true
					config.log.disabled = false
					config.log.level = server.loglevel
					config.log.output = log_path
				end
			else
				config = require(require_dir .. "util_sing-box").gen_config_server(server)
			end
			if _G.type(config) == "table" and next(config) then
				bin_dst = stage_bin(api.get_app_path("sing-box"), "sing-box")
				subcmd = "run --disable-color -c " .. config_file
			end
		end

		if _G.type(config) == "table" and next(config) and bin_dst and subcmd then
			local f, err = io.open(config_file, "w")
			if f and err == nil then
				f:write(api.json_stringify(config, 1))
				f:close()
			end
			local chk_rc = sys.call(string.format("%s check --disable-color -c %s >/dev/null 2>&1", api.util.shellquote(bin_dst), api.util.shellquote(config_file)))
			if chk_rc ~= 0 then
				log(string.format("错误：%s 配置校验未通过 (sing-box check -c %s)，已跳过启动该实例！", remarks, config_file))
				api.remove(config_file)
				return
			end
			log(string.format("%s 生成配置文件并交由 procd 守护运行 - %s", remarks, config_file))
			local fw_allow = (server.firewall_allow == "1" and port and port >= 1 and port <= 65535) and "1" or "0"
			local fw_src = sanitize_zone(server.firewall_allow_src)
			rows[#rows + 1] = table.concat({
				id,
				bin_dst,
				subcmd,
				log_path,
				fw_allow,
				fw_src,
				port and tostring(port) or "",
			}, "|")
		end
	end)

	local mf = io.open(MANIFEST_FILE, "w")
	if mf then
		if #rows > 0 then
			mf:write(table.concat(rows, "\n") .. "\n")
		end
		mf:close()
	end
end

-- Legacy direct start/stop fallback compatibility
local function start()
	stop_processes()
	prepare()
	local mf = io.open(MANIFEST_FILE, "r")
	if not mf then return end
	for line in mf:lines() do
		local id, bin_dst, subcmd, log_path = line:match("^([^|]+)|([^|]+)|([^|]+)|([^|]*)")
		if id and bin_dst and subcmd then
			local out = (log_path and log_path ~= "") and log_path or "/dev/null"
			cmd(string.format("%s %s </dev/null >>%s 2>&1 &", api.util.shellquote(bin_dst), subcmd, api.util.shellquote(out)))
		end
	end
	mf:close()
end

local function stop()
	stop_processes()
	cleanup_legacy_uci_firewall_rules()
	api.remove(CONFIG_PATH, LOG_APP_FILE)
end

if action == "prepare" then
	prepare()
elseif action == "cleanup" then
	cleanup_legacy_uci_firewall_rules()
	api.remove(CONFIG_PATH)
elseif action == "start" then
	start()
elseif action == "stop" then
	stop()
end
