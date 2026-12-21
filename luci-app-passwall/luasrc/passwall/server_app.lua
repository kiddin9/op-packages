#!/usr/bin/lua

local action = arg[1]
local api = require "luci.passwall.api"
local sys = api.sys
local uci = api.uci
local jsonc = api.jsonc

local CONFIG = api.s_config
local CONFIG_PATH = api.S_TMP_PATH
local LOG_APP_FILE = "/tmp/log/" .. CONFIG .. ".log"
local TMP_BIN_PATH = CONFIG_PATH .. "/bin"
local require_dir = "luci.passwall."

local function log(...)
	local f, err = io.open(LOG_APP_FILE, "a")
	if f and err == nil then
		local str = os.date("%Y-%m-%d %H:%M:%S: ") .. table.concat({...}, " ")
		f:write(str .. "\n")
		f:close()
	end
end

local function cmd(cmd)
	sys.call(cmd)
end

local function ln_run(s, d, command, output)
	if not s or s == "" then return nil end
	if not output then
		output = "/dev/null"
	end
	d = TMP_BIN_PATH .. "/" .. d
	cmd(string.format("ln -sf %s %s 2>/dev/null", api.util.shellquote(s), api.util.shellquote(d)))
	return string.format("%s >%s 2>&1 &", d .. " " .. command, output)
end

local function remove_firewall_rules(defer_commit)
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
		if not defer_commit then
			api.uci_save(uci, "firewall", true, true)
		end
		return true
	end
	return false
end

local function start()
	local enabled = tonumber(api.uci_get_s("@global[0]", "enable") or 0)
	if enabled == nil or enabled == 0 then
		return
	end

	-- 启动前清理所有旧防火墙规则
	local fw_changed = remove_firewall_rules(true)

	cmd(string.format("mkdir -p %s %s", CONFIG_PATH, TMP_BIN_PATH))
	cmd(string.format("touch %s", LOG_APP_FILE))
	local firewall_num = 0
	api.uci_foreach_s("server", function(server)
		local id = server[".name"]
		local enable = server.enable
		if enable and tonumber(enable) == 1 then
			local enable_log = server.log
			local log_path = nil
			if enable_log and enable_log == "1" then
				log_path = CONFIG_PATH .. "/" .. id .. ".log"
			else
				log_path = nil
			end
			local remarks = server.remarks
			local port = tonumber(server.port)
			local bin
			local config = {}
			local config_file = CONFIG_PATH .. "/" .. id .. ".json"
			local udp_forward = 1
			local type = server.type or ""
			if type == "Xray" then
				if server.custom == "1" and server.config_str then
					config = jsonc.parse(api.base64Decode(server.config_str))
					if log_path then
						if not config.log then
							config.log = {}
						end
						config.log.loglevel = server.loglevel
					end
				else
					config = require(require_dir .. "util_xray").gen_config_server(server)
				end
				bin = ln_run(api.get_app_path("xray"), "xray", "run -c " .. config_file, log_path)
			elseif type == "sing-box" then
				local sb_ok, sb_ver = api.check_singbox_version()
				if not sb_ok then
					log(string.format("错误：%s 启动失败 — 当前 Sing-Box 版本 (%s) 低于最低支持基线 %s+，请升级 Sing-Box 核心！", remarks or id, (sb_ver ~= "" and sb_ver or "未知"), api.SINGBOX_MIN_VERSION))
					return
				end
				if server.custom == "1" and server.config_str then
					config = jsonc.parse(api.base64Decode(server.config_str))
					if log_path then
						if not config.log then
							config.log = {}
						end
						config.log.timestamp = true
						config.log.disabled = false
						config.log.level = server.loglevel
						config.log.output = log_path
					end
				else
					config = require(require_dir .. "util_sing-box").gen_config_server(server)
				end
				if config and next(config) then
					bin = ln_run(api.get_app_path("sing-box"), "sing-box", "run -c " .. config_file, log_path)
				end
			elseif type == "Hysteria2" then
				if server.custom == "1" and server.config_str then
					config = jsonc.parse(api.base64Decode(server.config_str))
				else
					config = require(require_dir .. "util_hysteria2").gen_config_server(server)
				end
				bin = ln_run(api.get_app_path("hysteria"), "hysteria", "-c " .. config_file .. " server", log_path)
			end

			if config and next(config) then
				local f, err = io.open(config_file, "w")
				if f and err == nil then
					f:write(jsonc.stringify(config, 1))
					f:close()
				end
				log(string.format("%s 生成配置文件并运行 - %s", remarks, config_file))
			end

			if bin then
				cmd(bin)
			end

			local firewall_allow = server.firewall_allow
			if firewall_allow == "1" then
				firewall_num = firewall_num + 1
				local uid = CONFIG .. "_" .. id
				uci:section("firewall", "rule", uid)
				uci:set("firewall", uid, "name", uid)
				uci:set("firewall", uid, "src", server.firewall_allow_src or "wan")
				uci:set("firewall", uid, "dest_port", port)
				uci:set("firewall", uid, "target", "ACCEPT")
			end
		end
	end)
	if firewall_num > 0 or fw_changed then
		api.uci_save(uci, "firewall", true, true)
	end
end

local function stop()
	cmd(string.format("busybox pgrep -af %s | awk '!/server_app\\.lua/{print $1}' | xargs -r kill -9 >/dev/null 2>&1", api.util.shellquote(CONFIG_PATH .. "/")))
	remove_firewall_rules()
	api.remove(CONFIG_PATH, LOG_APP_FILE)
end

if action then
	if action == "start" then
		start()
	elseif action == "stop" then
		stop()
	end
end
