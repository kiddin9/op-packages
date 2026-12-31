module("luci.kwall.api", package.seeall)
appname = "kwall"
c_config = "kwall"
s_config = "kwall_server"
local com = require "luci.kwall.com"
nixio = require "nixio"
require "nixio.util"
fs = require "nixio.fs"
sys = require "luci.sys"
uci = require "luci.model.uci".cursor()
util = require "luci.util"
datatypes = require "luci.cbi.datatypes"
jsonc = require "luci.jsonc"
i18n = require "luci.i18n"

if not os.getenv("REQUEST_METHOD") then
	local _ok_cfg, _lcfg = pcall(require, "luci.config")
	local _lang = uci:get("luci", "main", "lang") or "auto"
	if _lang == "auto" and _ok_cfg and _lcfg and _lcfg.main and _lcfg.main.auto_lang then
		_lang = _lcfg.main.auto_lang
	end
	if _lang == "auto" then
		_lang = i18n.default or "en"
		for k in util.kspairs(uci:get_all("luci", "languages") or {}) do
			if k:sub(1, 1) ~= "." and k ~= "en" then
				_lang = k
				break
			end
		end
	end
	if i18n.setlanguage then
		pcall(i18n.setlanguage, _lang)
	end
end

local _ok_xml, _luci_xml = pcall(require, "luci.xml")
local _raw_pcdata = (_ok_xml and _luci_xml and _luci_xml.pcdata) or (util and util.pcdata)
function pcdata(val)
	if val == nil then return "" end
	local s = tostring(val)
	if _raw_pcdata then
		local r = _raw_pcdata(s)
		if r ~= nil then return r end
	end
	return (s:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"):gsub('"', "&#34;"):gsub("'", "&#39;"))
end

-- Guard against OpenWrt luci.jsonc.stringify emitting `null` when a non-cyclic Lua table is referenced in two places (e.g. dns.rules & route.rules)
local function _unshare_json_tables(v, active, visited)
	if type(v) ~= "table" then return v end
	if active[v] then return nil end
	local need_copy = visited[v]
	visited[v] = true
	active[v] = true
	if need_copy then
		local out = {}
		for k, child in pairs(v) do
			out[k] = _unshare_json_tables(child, active, visited)
		end
		active[v] = nil
		return out
	end
	for k, child in pairs(v) do
		if type(child) == "table" then
			local nc = _unshare_json_tables(child, active, visited)
			if nc ~= child then v[k] = nc end
		end
	end
	active[v] = nil
	return v
end

function json_stringify(val, pretty)
	if type(val) == "table" then
		val = _unshare_json_tables(val, {}, {})
	end
	if pretty ~= nil then
		return jsonc.stringify(val, pretty)
	end
	return jsonc.stringify(val)
end

curl_args = { "-skfL", "--connect-timeout 3", "--retry 3", "-H 'Accept: */*'" }
DIRECT_GID = 9922

LOCK_PREFIX = "/var/lock/" .. c_config
LOG_FILE = "/tmp/log/" .. c_config .. ".log"
PROC_MEMINFO_PATH = "/proc/meminfo"

function is_fakedns_enabled(shunt_node, cur_uci)
	local rf
	if cur_uci and type(cur_uci.get) == "function" then
		rf = cur_uci:get(c_config, "@global[0]", "remote_fakedns")
	else
		rf = uci_get_c("@global[0]", "remote_fakedns")
	end
	if rf == "1" then return true end
	if rf == "0" then return false end
	if type(shunt_node) == "table" and shunt_node.fakedns == "1" then
		return true
	end
	return false
end

function get_mem_available_kb()
	local raw = PROC_MEMINFO_PATH and fs.access(PROC_MEMINFO_PATH) and fs.readfile(PROC_MEMINFO_PATH) or nil
	if not raw or raw == "" then return nil end
	local avail = tonumber(raw:match("MemAvailable:%s*(%d+)"))
	if avail and avail > 0 then return avail end
	local mf = tonumber(raw:match("MemFree:%s*(%d+)"))
	if not mf then return nil end
	local mb = tonumber(raw:match("Buffers:%s*(%d+)")) or 0
	local mc = tonumber(raw:match("\nCached:%s*(%d+)")) or tonumber(raw:match("^Cached:%s*(%d+)")) or 0
	return mf + mb + mc
end
TMP_PATH = "/tmp/etc/" .. c_config
CACHE_PATH = TMP_PATH .. "_tmp"
S_TMP_PATH = "/tmp/etc/" .. s_config
TMP_IFACE_PATH = TMP_PATH .. "/iface"

function log(...)
	local result = os.date("%Y-%m-%d %H:%M:%S: ") .. table.concat({...}, " ")
	local f, err = io.open(LOG_FILE, "a")
	if f and err == nil then
		f:write(result .. "\n")
		f:close()
	end
end

local _cached_is_old_uci = nil
function is_old_uci()
	if _cached_is_old_uci ~= nil then
		return _cached_is_old_uci
	end
	if type(uci) == "table" and type(uci.get_session_id) == "function" then
		_cached_is_old_uci = false
		return false
	end
	local raw = fs.access("/usr/lib/lua/luci/model/uci.lua") and (fs.readfile("/usr/lib/lua/luci/model/uci.lua") or "") or ""
	if raw:find("util%.ubus%s*%(%s*[\"']uci[\"']") then
		_cached_is_old_uci = false
	elseif raw:find("require%s*%(?%s*[\"']uci[\"']") then
		_cached_is_old_uci = true
	else
		_cached_is_old_uci = false
	end
	return _cached_is_old_uci
end

SINGLETON_STYPES = {
	global = true,
	global_other = true,
	global_delay = true,
	global_forwarding = true,
	global_singbox = true,
	global_rules = true,
	global_subscribe = true,
	global_app = true,
}

function resolve_uci_section(cursor, config, section, create_if_missing)
	if type(section) ~= "string" or section:sub(1, 1) ~= "@" then
		return section
	end
	local stype, idx_s = section:match("^@([%w_]+)%[(%d+)%]$")
	if not stype then
		return section
	end
	local target_idx = tonumber(idx_s) or 0
	local cur = cursor or uci
	local found = nil
	local i = 0
	cur:foreach(config, stype, function(s)
		if i == target_idx then
			found = s[".name"]
			return false
		end
		i = i + 1
	end)
	if not found and create_if_missing and target_idx == 0 and SINGLETON_STYPES[stype] then
		found = cur:add(config, stype)
	end
	return found or section
end

function uci_del(config, section, option)
	local real_sec = resolve_uci_section(uci, config, section, false)
	if option then
		return uci:delete(config, real_sec, option)
	else
		return uci:delete(config, real_sec)
	end
end

function uci_get(config, section, option)
	if not section then
		return uci:get_all(config)
	end
	local real_sec = resolve_uci_section(uci, config, section, false)
	if option then
		return uci:get(config, real_sec, option) or nil
	else
		return uci:get_all(config, real_sec)
	end
end

function uci_set(config, section, option, value)
	if value == nil or value == false then
		return option and uci_del(config, section, option) or nil
	elseif value == true then
		value = "1"
	elseif type(value) == "number" then
		value = tostring(value)
	end
	if (type(value) == "string" or type(value) == "table") and #value > 0 then
		local real_sec = resolve_uci_section(uci, config, section, true)
		if option then
			if type(value) == "table" then
				return uci:set_list(config, real_sec, option, value)
			else
				return uci:set(config, real_sec, option, value)
			end
		else
			return uci:set(config, real_sec, value)
		end
	elseif option then
		return uci_del(config, section, option)
	end
end

function uci_del_c(section, option)
	return uci_del(c_config, section, option)
end

function uci_foreach_c(stype, func)
	uci:foreach(c_config, stype, func)
end

function uci_get_c(section, option)
	if section == "socks_failover" then
		local tbl = {
			[".type"] = "socks",
			[".name"] = "socks_failover",
			enabled = "1",
			bind_local = "1",
			port = get_cache_var("FAILOVER_PORT") or "2078",
			mixed = "0",
			enable_auth = "0",
			http_port = "0",
			uot = "0",
			node = get_cache_var("FAILOVER_MAIN_NODE") or uci_get(c_config, "@global[0]", "node"),
		}
		if option then
			return tbl[option]
		end
		return tbl
	end
	return uci_get(c_config, section, option)
end

function uci_set_c(section, option, value)
	return uci_set(c_config, section, option, value)
end

function uci_save_c(commit, apply)
	return uci_save(uci, c_config, commit, apply)
end


function uci_foreach_s(stype, func)
	uci:foreach(s_config, stype, func)
end

function uci_get_s(section, option)
	return uci_get(s_config, section, option)
end

function uci_set_s(section, option, value)
	return uci_set(s_config, section, option, value)
end

function uci_save_s(commit, apply)
	return uci_save(uci, s_config, commit, apply)
end

local _uci_commit_seq = 0

function count_uci_changes(cursor)
	if not cursor then cursor = uci end
	local ok, all_ch = pcall(function() return cursor:changes() end)
	if not ok or type(all_ch) ~= "table" then return 0 end
	local total = 0
	for _, pkg_ch in pairs(all_ch) do
		if type(pkg_ch) == "table" then
			if pkg_ch[1] ~= nil then
				total = total + #pkg_ch
			else
				for _, sec_ch in pairs(pkg_ch) do
					if type(sec_ch) == "table" then
						for _ in pairs(sec_ch) do total = total + 1 end
					else
						total = total + 1
					end
				end
			end
		end
	end
	return total
end

function uci_commit_without_procd(cursor, config)
	if not cursor then cursor = uci end
	if not config or config == "" then config = c_config end

	local tuples = {}
	local ok_ch, raw_ch = pcall(function() return cursor:changes(config) end)
	if ok_ch and type(raw_ch) == "table" then
		if type(raw_ch[1]) == "table" and type(raw_ch[1][1]) == "string" then
			tuples = raw_ch
		elseif type(raw_ch[config]) == "table" and type(raw_ch[config][1]) == "table" and type(raw_ch[config][1][1]) == "string" then
			tuples = raw_ch[config]
		else
			local dict_pkg = (type(raw_ch[config]) == "table" and raw_ch[config][1] == nil) and raw_ch[config] or nil
			if type(dict_pkg) == "table" then
				for sec, sec_tbl in pairs(dict_pkg) do
					if type(sec) == "string" and sec ~= "" and type(sec_tbl) == "table" then
						if type(sec_tbl[".type"]) == "string" and sec_tbl[".type"] ~= "" then
							tuples[#tuples + 1] = { "set", sec, sec_tbl[".type"] }
						end
						for opt, val in pairs(sec_tbl) do
							if type(opt) == "string" and opt:sub(1, 1) ~= "." then
								if val == "" then
									tuples[#tuples + 1] = { "remove", sec, opt }
								elseif type(val) == "table" then
									tuples[#tuples + 1] = { "remove", sec, opt }
									for _, item in ipairs(val) do
										tuples[#tuples + 1] = { "list-add", sec, opt, tostring(item) }
									end
								else
									tuples[#tuples + 1] = { "set", sec, opt, tostring(val) }
								end
							end
						end
					end
				end
			end
		end
	end

	local q_cfg = util.shellquote(tostring(config))
	local lock_file = LOCK_PREFIX .. "_uci_commit.lock"
	local q_lock = util.shellquote(lock_file)

	if #tuples > 0 then
		-- Clear rpcd's session delta (/var/run/rpcd/uci-<ses>/<config>) BEFORE replaying
		-- into /tmp/.uci/<config> so LuCI shows 0 unsaved changes and CLI list-add never duplicates.
		pcall(function() cursor:revert(config) end)

		local cmds = { "uci -q revert " .. q_cfg }
		local anon_vars = {}
		local anon_idx = 0

		local function fmt_sec_expr(sec, suffix)
			local av = anon_vars[sec]
			if av then
				return util.shellquote(tostring(config) .. ".") .. '"$' .. av .. '"' .. util.shellquote(suffix or "")
			end
			return util.shellquote(tostring(config) .. "." .. tostring(sec) .. (suffix or ""))
		end

		for _, t in ipairs(tuples) do
			local cmd, sec, a3, a4 = t[1], t[2], t[3], t[4]
			if type(cmd) == "string" and type(sec) == "string" and sec ~= "" then
				if cmd == "add" and type(a3) == "string" and a3 ~= "" then
					anon_idx = anon_idx + 1
					local vname = "_kwl_s" .. tostring(anon_idx)
					anon_vars[sec] = vname
					cmds[#cmds + 1] = vname .. "=$(uci -q add " .. q_cfg .. " " .. util.shellquote(a3) .. ")"
				elseif cmd == "set" then
					if a4 ~= nil then
						cmds[#cmds + 1] = "uci -q set " .. fmt_sec_expr(sec, "." .. tostring(a3) .. "=" .. tostring(a4))
					elseif a3 ~= nil then
						cmds[#cmds + 1] = "uci -q set " .. fmt_sec_expr(sec, "=" .. tostring(a3))
					end
				elseif cmd == "remove" then
					if a3 ~= nil and a3 ~= "" then
						cmds[#cmds + 1] = "uci -q delete " .. fmt_sec_expr(sec, "." .. tostring(a3))
					else
						cmds[#cmds + 1] = "uci -q delete " .. fmt_sec_expr(sec, "")
					end
				elseif cmd == "list-add" and a3 ~= nil and a4 ~= nil then
					cmds[#cmds + 1] = "uci -q add_list " .. fmt_sec_expr(sec, "." .. tostring(a3) .. "=" .. tostring(a4))
				elseif cmd == "list-del" and a3 ~= nil then
					if a4 ~= nil then
						cmds[#cmds + 1] = "uci -q del_list " .. fmt_sec_expr(sec, "." .. tostring(a3) .. "=" .. tostring(a4))
					else
						cmds[#cmds + 1] = "uci -q delete " .. fmt_sec_expr(sec, "." .. tostring(a3))
					end
				elseif cmd == "order" then
					local pos = tonumber(a4 or a3)
					if pos then
						cmds[#cmds + 1] = "uci -q reorder " .. fmt_sec_expr(sec, "=" .. tostring(pos))
					end
				elseif cmd == "rename" and a3 ~= nil then
					if a4 ~= nil then
						cmds[#cmds + 1] = "uci -q rename " .. fmt_sec_expr(sec, "." .. tostring(a3) .. "=" .. tostring(a4))
					else
						cmds[#cmds + 1] = "uci -q rename " .. fmt_sec_expr(sec, "=" .. tostring(a3))
					end
				end
			end
		end
		cmds[#cmds + 1] = "uci -q commit " .. q_cfg

		local flock_sh = "if command -v flock >/dev/null 2>&1; then if ! flock -xn 9 2>/dev/null; then _fw=0; while [ $_fw -lt 15 ]; do sleep 1; flock -xn 9 2>/dev/null && break; _fw=$((_fw+1)); done; fi; fi"
		if #cmds > 120 then
			_uci_commit_seq = _uci_commit_seq + 1
			local pid = (nixio and nixio.getpid and nixio.getpid()) or math.random(10000, 99999)
			local tmp_sh = string.format("/tmp/.kwl_uci_%s_%d.sh", tostring(pid), _uci_commit_seq)
			fs.writefile(tmp_sh, table.concat(cmds, "\n") .. "\n")
			exec_call(string.format(
				"( %s\n/bin/sh %s ) 9>%s",
				flock_sh, util.shellquote(tmp_sh), q_lock
			))
			pcall(fs.unlink, tmp_sh)
		else
			exec_call(string.format(
				"( %s\n%s ) 9>%s",
				flock_sh, table.concat(cmds, "\n"), q_lock
			))
		end
	else
		local flock_sh = "if command -v flock >/dev/null 2>&1; then if ! flock -xn 9 2>/dev/null; then _fw=0; while [ $_fw -lt 15 ]; do sleep 1; flock -xn 9 2>/dev/null && break; _fw=$((_fw+1)); done; fi; fi"
		local has_isolated_sid = (type(cursor.get_session_id) == "function")
			and (cursor:get_session_id() ~= nil and cursor:get_session_id() ~= "")
		if has_isolated_sid then
			pcall(function() cursor:revert(config) end)
		end
		exec_call(string.format(
			"( %s\nuci -q commit %s ) 9>%s",
			flock_sh, q_cfg, q_lock
		))
	end
end

function uci_save(cursor, config, commit, apply)
	if not cursor then cursor = uci end
	local safe_cfg = tostring(config or c_config)
	if not safe_cfg:match("^[%w_%-]+$") then return end
	if is_old_uci() then
		cursor:save(safe_cfg)
		if commit then
			cursor:commit(safe_cfg)
			if apply then
				sys.call("(/etc/init.d/" .. safe_cfg .. " reload) </dev/null >/dev/null 2>&1 &")
			end
		end
	else
		commit = true
		if commit then
			if apply then
				cursor:commit(safe_cfg)
			else
				uci_commit_without_procd(cursor, safe_cfg)
			end
		end
	end
end

local function exec_locked_uci_batch(cmds_tbl)
	if type(cmds_tbl) ~= "table" or #cmds_tbl == 0 then return 0, "" end
	local q_lock = util.shellquote(LOCK_PREFIX .. "_uci_commit.lock")
	local flock_sh = "if command -v flock >/dev/null 2>&1; then if ! flock -xn 9 2>/dev/null; then _fw=0; while [ $_fw -lt 15 ]; do sleep 1; flock -xn 9 2>/dev/null && break; _fw=$((_fw+1)); done; fi; fi"
	return exec_call(string.format("( %s\n%s ) 9>%s", flock_sh, table.concat(cmds_tbl, "\n"), q_lock))
end

function sh_uci_set(config, section, option, val, commit)
	local cmds = {}
	if option == nil or option == "" then
		local expr = string.format("%s.%s=%s", tostring(config), tostring(section), tostring(val or ""))
		cmds[#cmds + 1] = "uci -q set " .. util.shellquote(expr)
	elseif type(val) == "table" then
		local prefix = string.format("%s.%s.%s", tostring(config), tostring(section), tostring(option))
		cmds[#cmds + 1] = "uci -q delete " .. util.shellquote(prefix)
		for _, item in ipairs(val) do
			cmds[#cmds + 1] = "uci -q add_list " .. util.shellquote(prefix .. "=" .. tostring(item))
		end
	else
		local expr = string.format("%s.%s.%s=%s", tostring(config), tostring(section), tostring(option), tostring(val))
		cmds[#cmds + 1] = "uci -q set " .. util.shellquote(expr)
	end
	if commit then
		cmds[#cmds + 1] = "uci -q commit " .. util.shellquote(tostring(config))
	end
	exec_locked_uci_batch(cmds)
end

function sh_uci_reorder(config, section, index, commit)
	local expr = string.format("%s.%s=%d", tostring(config), tostring(section), tonumber(index) or 0)
	local cmds = { "uci -q reorder " .. util.shellquote(expr) }
	if commit then
		cmds[#cmds + 1] = "uci -q commit " .. util.shellquote(tostring(config))
	end
	exec_locked_uci_batch(cmds)
end

function ensure_singleton_sections(types_list)
	local list = types_list or { "global", "global_other", "global_delay", "global_forwarding", "global_singbox", "global_app" }
	local cur = require("luci.model.uci").cursor()
	local cmds = {}
	for _, st in ipairs(list) do
		local exists = false
		cur:foreach(c_config, st, function()
			exists = true
			return false
		end)
		if not exists then
			cmds[#cmds + 1] = "uci -q add " .. util.shellquote(tostring(c_config)) .. " " .. util.shellquote(tostring(st)) .. " >/dev/null"
		end
	end
	if #cmds > 0 then
		cmds[#cmds + 1] = "uci -q commit " .. util.shellquote(tostring(c_config))
		exec_locked_uci_batch(cmds)
		uci = require("luci.model.uci").cursor()
		return true
	end
	return false
end

function is_server_menu_visible()
	local cur = require("luci.model.uci").cursor()
	if cur:get(s_config, "global", "enable") == "1" then
		return true
	end
	local pinned = nil
	cur:foreach(c_config, "global_other", function(s)
		if s.show_server_menu ~= nil then
			pinned = (s.show_server_menu == "1")
			return false
		end
	end)
	if pinned == nil then
		cur:foreach(c_config, "global", function(s)
			if s.show_server_menu ~= nil then
				pinned = (s.show_server_menu == "1")
				return false
			end
		end)
	end
	return pinned == true
end

function flush_luci_menu_cache()
	sys.call("rm -rf /tmp/luci-indexcache /tmp/luci-indexcache.* /tmp/luci-modulecache /tmp/luci-modulecache.* >/dev/null 2>&1")
	sys.call("touch -c /usr/lib/lua/luci/controller/kwall.lua >/dev/null 2>&1")
	sys.call("( /etc/init.d/rpcd reload || killall -HUP rpcd ) </dev/null >/dev/null 2>&1")
end

local _cache_var_memo = { mtime = -1, size = -1, map = {} }

local function _parse_shell_var_file(raw)
	local map = {}
	if type(raw) ~= "string" or raw == "" then return map end
	for line in raw:gmatch("[^\r\n]+") do
		local k, v = line:match("^([A-Za-z_][A-Za-z0-9_]*)=(.*)$")
		if k and v then
			if v:sub(1, 1) == "'" and v:sub(-1) == "'" and #v >= 2 then
				v = v:sub(2, -2):gsub("'\\''", "'")
			elseif v:sub(1, 1) == '"' and v:sub(-1) == '"' and #v >= 2 then
				v = v:sub(2, -2):gsub('\\(["\\$`])', "%1")
			end
			if v ~= "" then
				map[k] = v
			end
		end
	end
	return map
end

function del_cache_var(key)
	_cache_var_memo.mtime = -1
	sys.call(string.format('. /usr/share/kwall/utils.sh ; del_cache_var %s', util.shellquote(tostring(key))))
end

function set_cache_var(key, val)
	_cache_var_memo.mtime = -1
	sys.call(string.format('. /usr/share/kwall/utils.sh ; set_cache_var %s %s', util.shellquote(tostring(key)), util.shellquote(tostring(val))))
end

function get_cache_var(key)
	if type(key) ~= "string" or not key:match("^[A-Za-z_][A-Za-z0-9_]*$") then
		return nil
	end
	local var_file = TMP_PATH .. "/var"
	local st = fs.stat(var_file)
	if not st or (st.size or 0) <= 0 then
		_cache_var_memo.mtime = 0
		_cache_var_memo.size = 0
		_cache_var_memo.map = {}
		return nil
	end
	if st.mtime ~= _cache_var_memo.mtime or st.size ~= _cache_var_memo.size then
		_cache_var_memo.map = _parse_shell_var_file(fs.readfile(var_file) or "")
		_cache_var_memo.mtime = st.mtime
		_cache_var_memo.size = st.size
	end
	return _cache_var_memo.map[key]
end

function get_new_port(start_port, protocol)
	start_port = tonumber(start_port) or "auto"
	if protocol ~= "tcp" and protocol ~= "udp" then protocol = "tcp,udp" end
	local cmd_format = ". /usr/share/kwall/utils.sh ; get_new_port %s %s"
	return tonumber(trim(sys.exec(string.format(cmd_format, util.shellquote(tostring(start_port)), util.shellquote(protocol))) or ""))
end

local _exec_seq = 0
function exec_call(cmd)
	_exec_seq = (_exec_seq + 1) % 900000
	local tag = "\001__RC__" .. tostring(100000 + _exec_seq) .. "\001"
	local f = io.popen('(' .. cmd .. ') 2>&1; printf "\\n' .. tag .. '%d" "$?"')
	if not f then
		return 255, ""
	end
	local out = f:read("*a") or ""
	f:close()
	local rc = out:match(tag .. "(%d+)%s*$")
	if not rc then
		return 255, trim(out)
	end
	out = out:gsub("\n?" .. tag .. "%d+%s*$", "")
	return tonumber(rc), trim(out)
end

function exec_call_as_gid(cmd, gid)
	local reader, writer = nixio.pipe()
	if not reader then return 255, "Unable to create command pipe" end
	local pid = nixio.fork()
	if not pid then
		reader:close()
		writer:close()
		return 255, "Unable to fork command"
	elseif pid == 0 then
		reader:close()
		nixio.dup(writer, nixio.stdout)
		nixio.dup(writer, nixio.stderr)
		writer:close()
		if not nixio.setgid(gid) then os.exit(1) end
		nixio.exec("/bin/sh", "-c", cmd)
		os.exit(127)
	end
	writer:close()
	local out = reader:readall() or ""
	reader:close()
	local _, status, code = nixio.waitpid(pid)
	return status == "exited" and code or 255, trim(out)
end

function exec_call_as_direct(cmd)
	return exec_call_as_gid(cmd, DIRECT_GID)
end

function base64Decode(text)
	if type(text) ~= "string" then return "" end
	local encoded = text:gsub("%z", ""):gsub("%s+", ""):gsub("%c", ""):gsub("_", "/"):gsub("-", "+"):gsub("=+$", "")
	if encoded == "" then return text end
	if not encoded:match("^[A-Za-z0-9+/]+$") then return text end
	local mod4 = #encoded % 4
	if mod4 == 1 then return text end
	local padded = encoded .. string.rep("=", (4 - mod4) % 4)
	local result = nixio.bin.b64decode(padded)
	if not result then return text end
	return (result:gsub("%z", ""))
end

function base64Encode(text)
	if not text then return nil end
	return nixio.bin.b64encode(text)
end

function UrlEncode(szText)
	if type(szText) ~= "string" then return "" end
	return (szText:gsub("([^%w%-_%.%~])", function(c)
		return string.format("%%%02X", string.byte(c))
	end))
end

function UrlDecode(szText)
	if type(szText) ~= "string" then return "" end
	return szText and szText:gsub("%+", " "):gsub("%%(%x%x)", function(h)
		return string.char(tonumber(h, 16))
	end) or nil
end

-- Scoped network-identifier sanitizer (ports, IP/CIDR/MAC, DNS servers, FWMark, node host/port).
-- Never apply to passwords, keys, remarks, URL query secrets, or regex rules.
local FULLWIDTH_DIGITS = {
	["\239\188\144"] = "0", ["\239\188\145"] = "1", ["\239\188\146"] = "2", ["\239\188\147"] = "3", ["\239\188\148"] = "4",
	["\239\188\149"] = "5", ["\239\188\150"] = "6", ["\239\188\151"] = "7", ["\239\188\152"] = "8", ["\239\188\153"] = "9",
}

function normalize_net_token(raw, mode)
	if raw == nil then return "" end
	local s = tostring(raw)
	if s == "" then return "" end
	-- Strip UTF-8 zero-width spaces / BOM / word-joiner and convert ideographic space (U+3000)
	s = s:gsub("\239\187\191", "")
		:gsub("\226\128\139", "")
		:gsub("\226\128\140", "")
		:gsub("\226\128\141", "")
		:gsub("\226\129\160", "")
		:gsub("\227\128\128", " ")
	-- Full-width digits 0..9
	for fw, asc in pairs(FULLWIDTH_DIGITS) do
		s = s:gsub(fw, asc)
	end
	-- Full-width Chinese / CJK network punctuation
	s = s:gsub("\239\188\140", ",")
		:gsub("\227\128\129", ",")
		:gsub("\227\128\130", ".")
		:gsub("\239\188\142", ".")
		:gsub("\239\188\154", ":")
		:gsub("\239\188\155", ";")
		:gsub("\239\188\143", "/")
		:gsub("\239\188\131", "#")
		:gsub("\239\188\187", "[")
		:gsub("\239\188\189", "]")
	if mode == "ports" then
		s = s:gsub("\226\128\148", ":")
			:gsub("\226\128\147", ":")
			:gsub("\239\188\141", ":")
			:gsub("\239\189\158", ":")
			:gsub("[~%-;]", function(ch) return ch == ";" and "," or ":" end)
			:gsub("%s+", "")
			:gsub(",+", ",")
			:gsub("^,", "")
			:gsub(",$", "")
		return s
	elseif mode == "nospace" then
		return trim(s):gsub("%s+", "")
	end
	return trim(s)
end

-- Validate & normalize Sing-Box 1.12+ client TLS fragment_fallback_delay (50ms .. 5000ms).
-- Returns normalized Go duration string (e.g. "500ms") or "" when empty, and nil when invalid.
function normalize_fragment_fallback_delay(raw)
	local s = normalize_net_token(raw, "nospace"):lower()
	if s == "" or s == "0" or s == "default" or s == "auto" then
		return ""
	end
	local num_s, unit = s:match("^(%d+%.?%d*)([a-z]*)$")
	local n = tonumber(num_s)
	if not n or n <= 0 or (unit ~= "" and unit ~= "ms" and unit ~= "s") then
		return nil, "invalid"
	end
	local ms
	if unit == "s" then
		ms = math.floor(n * 1000 + 0.5)
	else
		ms = math.floor(n + 0.5)
	end
	if ms < 50 or ms > 5000 then
		return nil, "range"
	end
	return tostring(ms) .. "ms"
end

-- 计算文件 MD5
function md5_file(path)
	if type(path) ~= "string" or path == "" then return "" end
	local out = sys.exec("md5sum " .. util.shellquote(path) .. " 2>/dev/null")
	if not out then return "" end
	return out:match("^(%x+)") or ""
end

-- Pure-Lua 16-bit half-word RFC 1321 MD5 (zero subprocesses, zero temp files, LNUM int32-safe)
local _MD5_XOR8 = {}
for a = 0, 255 do
	local row = {}
	for b = 0, 255 do
		local r, p, x, y = 0, 1, a, b
		while x > 0 or y > 0 do
			if (x % 2) ~= (y % 2) then r = r + p end
			x = math.floor(x / 2)
			y = math.floor(y / 2)
			p = p * 2
		end
		row[b] = r
	end
	_MD5_XOR8[a] = row
end
local function _u16_xor(a, b)
	return _MD5_XOR8[math.floor(a / 256)][math.floor(b / 256)] * 256 + _MD5_XOR8[a % 256][b % 256]
end
local function _u16_and(a, b)
	local ah, al = math.floor(a / 256), a % 256
	local bh, bl = math.floor(b / 256), b % 256
	return ((ah + bh - _MD5_XOR8[ah][bh]) / 2) * 256 + ((al + bl - _MD5_XOR8[al][bl]) / 2)
end
local function _u16_or(a, b)
	local ah, al = math.floor(a / 256), a % 256
	local bh, bl = math.floor(b / 256), b % 256
	return ((ah + bh + _MD5_XOR8[ah][bh]) / 2) * 256 + ((al + bl + _MD5_XOR8[al][bl]) / 2)
end
local _MD5_K_LO, _MD5_K_HI = {}, {}
for i = 1, 64 do
	local v = math.floor(math.abs(math.sin(i)) * 4294967296)
	_MD5_K_HI[i] = math.floor(v / 65536) % 65536
	_MD5_K_LO[i] = v % 65536
end
local _MD5_S = {
	7,12,17,22, 7,12,17,22, 7,12,17,22, 7,12,17,22,
	5, 9,14,20, 5, 9,14,20, 5, 9,14,20, 5, 9,14,20,
	4,11,16,23, 4,11,16,23, 4,11,16,23, 4,11,16,23,
	6,10,15,21, 6,10,15,21, 6,10,15,21, 6,10,15,21,
}

function md5_string(str)
	if type(str) ~= "string" then return "" end
	local msgLen = #str
	local padLen = (56 - (msgLen + 1) % 64) % 64
	local bitLenLo = (msgLen * 8) % 4294967296
	local bitLenHi = math.floor((msgLen * 8) / 4294967296) % 4294967296
	local function le32(n)
		local b0 = n % 256; n = math.floor(n / 256)
		local b1 = n % 256; n = math.floor(n / 256)
		local b2 = n % 256; local b3 = math.floor(n / 256) % 256
		return string.char(b0, b1, b2, b3)
	end
	local msg = str .. "\128" .. string.rep("\0", padLen) .. le32(bitLenLo) .. le32(bitLenHi)
	local aL, aH = 0x2301, 0x6745
	local bL, bH = 0xab89, 0xefcd
	local cL, cH = 0xdcfe, 0x98ba
	local dL, dH = 0x5476, 0x1032
	local wL, wH = {}, {}
	for blk = 1, #msg, 64 do
		for j = 0, 15 do
			local p = blk + j * 4
			local b0, b1, b2, b3 = msg:byte(p, p + 3)
			wL[j] = b0 + b1 * 256
			wH[j] = b2 + b3 * 256
		end
		local AL, AH, BL, BH, CL, CH, DL, DH = aL, aH, bL, bH, cL, cH, dL, dH
		for i = 0, 63 do
			local fL, fH, g
			if i < 16 then
				fL = _u16_or(_u16_and(BL, CL), _u16_and(65535 - BL, DL))
				fH = _u16_or(_u16_and(BH, CH), _u16_and(65535 - BH, DH))
				g = i
			elseif i < 32 then
				fL = _u16_or(_u16_and(DL, BL), _u16_and(65535 - DL, CL))
				fH = _u16_or(_u16_and(DH, BH), _u16_and(65535 - DH, CH))
				g = (5 * i + 1) % 16
			elseif i < 48 then
				fL = _u16_xor(_u16_xor(BL, CL), DL)
				fH = _u16_xor(_u16_xor(BH, CH), DH)
				g = (3 * i + 5) % 16
			else
				fL = _u16_xor(CL, _u16_or(BL, 65535 - DL))
				fH = _u16_xor(CH, _u16_or(BH, 65535 - DH))
				g = (7 * i) % 16
			end
			local sL = AL + fL + _MD5_K_LO[i + 1] + wL[g]
			local sH = (AH + fH + _MD5_K_HI[i + 1] + wH[g] + math.floor(sL / 65536)) % 65536
			sL = sL % 65536
			local rot = _MD5_S[i + 1]
			if rot >= 16 then
				sL, sH = sH, sL
				rot = rot - 16
			end
			local p2 = 2 ^ rot
			local d2 = 65536 / p2
			local rL = (sL * p2) % 65536 + math.floor(sH / d2)
			local rH = (sH * p2) % 65536 + math.floor(sL / d2)
			local nL = BL + rL
			local nH = (BH + rH + math.floor(nL / 65536)) % 65536
			nL = nL % 65536
			AL, AH, DL, DH, CL, CH, BL, BH = DL, DH, CL, CH, BL, BH, nL, nH
		end
		aL = aL + AL; aH = (aH + AH + math.floor(aL / 65536)) % 65536; aL = aL % 65536
		bL = bL + BL; bH = (bH + BH + math.floor(bL / 65536)) % 65536; bL = bL % 65536
		cL = cL + CL; cH = (cH + CH + math.floor(cL / 65536)) % 65536; cL = cL % 65536
		dL = dL + DL; dH = (dH + DH + math.floor(dL / 65536)) % 65536; dL = dL % 65536
	end
	local function h16(w)
		return string.format("%02x%02x", w % 256, math.floor(w / 256))
	end
	return h16(aL) .. h16(aH) .. h16(bL) .. h16(bH) .. h16(cL) .. h16(cH) .. h16(dL) .. h16(dH)
end

-- 校验文件 SHA256
function verify_sha256(file, digest)
	if type(digest) ~= "string" then return false end
	local expected = digest:match("^sha256:(%x+)$")
	if not expected or #expected ~= 64 then return false end
	local code, output = exec_call("sha256sum " .. util.shellquote(file))
	local actual = output:match("^(%x+)%s")
	return code == 0 and actual ~= nil and actual:lower() == expected:lower()
end

--提取URL中的域名和端口(no ip)
function get_domain_port_from_url(url)
	local scheme, domain, port = string.match(url, "^(https?)://([%w%.%-]+):?(%d*)")
	if not domain then
		scheme, domain, port = string.match(url, "^(https?)://(%b[])([^:/]*)/?")
	end
	if not domain then return nil, nil end
	if domain:sub(1, 1) == "[" then domain = domain:sub(2, -2) end
	port = port ~= "" and tonumber(port) or (scheme == "https" and 443 or 80)
	if datatypes.ipaddr(domain) or datatypes.ip6addr(domain) then return nil, nil end
	return domain, port
end

DEFAULT_BROWSER_DOH_SUFFIXES = {
	"dns.google",
	"dns.google.com",
	"cloudflare-dns.com",
	"mozilla.cloudflare-dns.com",
	"one.one.one.one",
	"doh.opendns.com",
	"dns.quad9.net",
	"doh.dns.sb",
}

function sanitize_browser_doh_domain(raw_d)
	local s = trim(tostring(raw_d or "")):lower()
	s = s:gsub("^https?://", ""):gsub("[/%?#].*$", "")
	s = s:gsub("^%*%.", ""):gsub("^%.+", ""):gsub("%.+$", "")
	s = s:gsub(":%d+$", "")
	if s == "" or not s:find(".", 1, true) then return nil end
	if datatypes.ip4addr(s) or datatypes.ip6addr(s) then return nil end
	if not datatypes.hostname(s) then return nil end
	return s
end

function get_effective_browser_doh_domains(custom_list_override)
	local enabled = (uci_get_c("@global[0]", "block_browser_doh") == "1")
	local raw_list = custom_list_override
	if raw_list == nil then
		raw_list = uci_get_c("@global[0]", "browser_doh_domains")
	end
	local src = {}
	if type(raw_list) == "table" and #raw_list > 0 then
		src = raw_list
	elseif type(raw_list) == "string" and trim(raw_list) ~= "" then
		for tok in raw_list:gmatch("[^\r\n,%s]+") do
			src[#src + 1] = tok
		end
	else
		src = DEFAULT_BROWSER_DOH_SUFFIXES
	end
	local out, seen = {}, {}
	for _, item in ipairs(src) do
		local clean = sanitize_browser_doh_domain(item)
		if clean and not seen[clean] then
			seen[clean] = true
			out[#out + 1] = clean
		end
	end
	return enabled, out
end

local GFW_SINKHOLE_EXACT_V4 = {
	["0.0.0.0"] = true,
	["127.0.0.1"] = true,
	["8.7.198.45"] = true,
	["46.82.174.68"] = true,
	["59.24.3.173"] = true,
	["93.46.8.89"] = true,
	["203.98.7.65"] = true,
}

local function fast_ipv4_u32(ip)
	local a, b, c, d = tostring(ip or ""):match("^(%d+)%.(%d+)%.(%d+)%.(%d+)$")
	a, b, c, d = tonumber(a), tonumber(b), tonumber(c), tonumber(d)
	if not a or a > 255 or b > 255 or c > 255 or d > 255 then return nil end
	return ((a * 256 + b) * 256 + c) * 256 + d, a
end

local GFW_COLLATERAL_DECOY_V4_RANGES = {
	-- Meta / Facebook / Instagram collateral decoy blocks
	{ 520945664, 521011199 },   -- 31.13.0.0/16
	{ 1121714176, 1121779711 }, -- 66.220.0.0/16
	{ 1161756672, 1161822207 }, -- 69.63.0.0/16
	{ 1168834560, 1168900095 }, -- 69.171.0.0/16
	{ 2649751552, 2649817087 }, -- 157.240.0.0/16
	{ 2919235584, 2919301119 }, -- 173.252.0.0/16
	{ 3007102976, 3007103999 }, -- 179.60.192.0/22
	{ 3107764224, 3107765247 }, -- 185.60.216.0/22
	-- Twitter / X collateral decoy blocks
	{ 1760831488, 1760833535 }, -- 104.244.40.0/21
	{ 3342570496, 3342571519 }, -- 199.59.148.0/22
	-- Dropbox & classic edge decoy blocks
	{ 2726100992, 2726166527 }, -- 162.125.0.0/16
	{ 3400146944, 3400147967 }, -- 202.160.128.0/22
	{ 3106735104, 3106736127 }, -- 185.45.4.0/22
	{ 762448640, 762448895 },   -- 45.114.11.0/24
}

function is_gfw_sinkhole_ip(ip)
	local s = trim(tostring(ip or "")):lower()
	if s == "" or s == "::" or s == "::1" then return true end
	if GFW_SINKHOLE_EXACT_V4[s] then return true end
	local u32, o1 = fast_ipv4_u32(s)
	if u32 and (o1 == 0 or o1 == 127) then return true end
	return false
end

function is_gfw_collateral_decoy_ip(ip)
	local s = trim(tostring(ip or "")):lower()
	if is_gfw_sinkhole_ip(s) then return true end
	local u32 = fast_ipv4_u32(s)
	if u32 then
		for i = 1, #GFW_COLLATERAL_DECOY_V4_RANGES do
			local r = GFW_COLLATERAL_DECOY_V4_RANGES[i]
			if u32 >= r[1] and u32 <= r[2] then return true end
		end
		return false
	end
	-- Meta IPv6 2a03:2880::/29 decoy range (2a03:2880 .. 2a03:2887)
	local h2 = s:match("^2a03:288([0-7]):")
	if h2 then return true end
	return false
end

function resolve_via_direct_ip_doh(domain, custom_exec_fn)
	local clean_dom = trim(tostring(domain or "")):gsub("%.$", "")
	if clean_dom == "" or clean_dom:find("[^%w%.%-_]") then
		return {}, {}
	end
	local runner = custom_exec_fn or exec_call_as_direct
	local endpoints = {
		"https://223.5.5.5/resolve?name=" .. clean_dom .. "&type=A",
		"https://1.12.12.12/resolve?name=" .. clean_dom .. "&type=A",
	}
	for _, ep in ipairs(endpoints) do
		local rc, body = runner("curl -fsSL --connect-timeout 2 -m 3 -H 'Accept: application/dns-json' -- " .. util.shellquote(ep))
		if rc == 0 and type(body) == "string" and body ~= "" then
			local ok_j, parsed = pcall(jsonc.parse, body)
			if ok_j and type(parsed) == "table" and type(parsed.Answer) == "table" then
				local clean_ips, decoy_ips, seen = {}, {}, {}
				for _, ans in ipairs(parsed.Answer) do
					if type(ans) == "table" and (tonumber(ans.type) == 1 or tonumber(ans.type) == 28) then
						local aip = trim(tostring(ans.data or ""))
						if aip ~= "" and (datatypes.ip4addr(aip) or datatypes.ip6addr(aip)) and not seen[aip] and not is_gfw_sinkhole_ip(aip) then
							seen[aip] = true
							if is_gfw_collateral_decoy_ip(aip) then
								decoy_ips[#decoy_ips + 1] = aip
							else
								clean_ips[#clean_ips + 1] = aip
							end
						end
					end
				end
				if #clean_ips > 0 or #decoy_ips > 0 then
					return clean_ips, decoy_ips
				end
			end
		end
	end
	return {}, {}
end

function resolve_domain(domain, dns, opts)
	local clean_d = trim(tostring(domain or "")):gsub("^%[(.-)%]$", "%1")
	if clean_d == "" then return nil, "empty domain", 1 end
	if datatypes.ip4addr(clean_d) or datatypes.ip6addr(clean_d) then
		return { clean_d }
	end
	dns = dns or get_cache_var("LOCAL_DNS") or "223.5.5.5"
	local address, port = dns:match("^(.-)#(%d+)$")
	if not address then address, port = dns:match("^%[(.-)%]:(%d+)$") end
	if not address then address, port = dns:match("^([^:]+):(%d+)$") end
	address = (address or dns):gsub("^%[(.-)%]$", "%1")
	port = port or "53"
	local server = datatypes.ip6addr(address) and ("[" .. address .. "]") or address
	local dns_servers = {server .. ":" .. port, address .. "#" .. port, "223.5.5.5"}
	local udp_runner = (type(opts) == "table" and opts.udp_exec_fn) or exec_call_as_direct
	local doh_runner = (type(opts) == "table" and opts.doh_exec_fn) or nil
	if not (type(opts) == "table" and opts.skip_bb_ver) then
		local version = sys.exec("LC_ALL=C busybox nslookup -v 2>&1"):match("BusyBox v(%d+%.%d+%.%d+)")
		if version and compare_versions(version, "<", "1.35.0") then
			dns_servers[1], dns_servers[2] = dns_servers[2], dns_servers[1]
		end
	end
	local rc, result
	local suspect_decoy_ips, suspect_seen = {}, {}
	for _, dns_server in ipairs(dns_servers) do
		rc, result = udp_runner("LC_ALL=C busybox nslookup " .. util.shellquote(clean_d) .. " " .. util.shellquote(dns_server))
		local clean_ips, seen, answer = {}, {}, false
		for line in tostring(result or ""):gmatch("[^\r\n]+") do
			if line:match("^%s*Name:") then answer = true end
			local ip = answer and line:match("^%s*Address%s*%d*:%s*(%S+)")
			if ip and (datatypes.ip4addr(ip) or datatypes.ip6addr(ip)) and not seen[ip] then
				seen[ip] = true
				if not is_gfw_sinkhole_ip(ip) then
					if is_gfw_collateral_decoy_ip(ip) then
						if not suspect_seen[ip] then
							suspect_seen[ip] = true
							suspect_decoy_ips[#suspect_decoy_ips + 1] = ip
						end
					else
						clean_ips[#clean_ips + 1] = ip
					end
				end
			end
		end
		-- 0ms Fast-Path: Clean non-decoy IP returned immediately
		if #clean_ips > 0 then
			return clean_ips
		end
		-- If UDP-53 already hit a suspect decoy CIDR, cross-verify immediately via encrypted IP-DoH without repeating UDP-53 poisoning
		if #suspect_decoy_ips > 0 then
			break
		end
	end

	-- UDP-53 either failed or returned only suspect GFW collateral decoy/sinkhole IPs: cross-verify via encrypted numeric IP-DoH
	local doh_clean, doh_decoy = resolve_via_direct_ip_doh(clean_d, doh_runner)
	if #doh_clean > 0 then
		return doh_clean
	end
	if #doh_decoy > 0 then
		-- Encrypted DoH confirms target legitimately lives in Meta/Twitter/Dropbox CIDR (zero false-positive)
		return doh_decoy
	end
	if #suspect_decoy_ips > 0 then
		return suspect_decoy_ips
	end
	return nil, result, rc
end

function curl_base(url, file, args, direct)
	local clean_u = trim(tostring(url or ""))
	if clean_u == "" or clean_u:find("[\r\n%z]") or not clean_u:match("^https?://") then
		return 1, "Invalid URL"
	end
	local call_args = clone(args or {})
	if file and file ~= "" then
		call_args[#call_args + 1] = "-o " .. util.shellquote(file)
	end
	local cmd = string.format("curl %s -- %s", table_join(call_args), util.shellquote(clean_u))
	if direct then return exec_call_as_direct(cmd) end
	return exec_call(cmd)
end

function curl_proxy(url, file, args)
	--使用代理
	local socks_server = get_cache_var("GLOBAL_SOCKS_server")
	if socks_server and socks_server ~= "" then
		if not args then args = {} end
		local tmp_args = clone(args)
		tmp_args[#tmp_args + 1] = "-x socks5h://" .. socks_server
		return curl_base(url, file, tmp_args)
	end
	return 7, ""
end

function curl_logic(url, file, args)
	local return_code, result = curl_proxy(url, file, args)
	if not return_code or return_code ~= 0 then
		return_code, result = curl_direct(url, file, args)
	end
	return return_code, result
end

function curl_direct(url, file, args)
	if get_cache_var("ENABLED_DEFAULT_ACL") ~= "1" then
		return curl_base(url, file, args)
	end
	local tmp_args = clone(args or {})
	tmp_args[#tmp_args + 1] = "--noproxy '*'"
	local domain, port = get_domain_port_from_url(url)
	if domain then
		local ips, err = resolve_domain(domain)
		if not ips then return 6, err end
		for i, ip in ipairs(ips) do
			if datatypes.ip6addr(ip) then ips[i] = "[" .. ip .. "]" end
		end
		tmp_args[#tmp_args + 1] = "--resolve " .. util.shellquote(domain .. ":" .. port .. ":" .. table.concat(ips, ","))
	end
	return curl_base(url, file, tmp_args, true)
end

function curl_auto(url, file, args)
	if get_cache_var("ENABLED_DEFAULT_ACL") == "1" and (uci_get_c("@global[0]", "localhost_proxy") or "1") == "1" then
		local return_code, result = curl_base(url, file, args)
		if not return_code or return_code ~= 0 then
			return_code, result = curl_direct(url, file, args)
		end
		return return_code, result
	end
	return curl_logic(url, file, args)
end

function classify_github_url(url)
	local u = trim(url or "")
	local host = u:match("^https?://([^/:?#]+)")
	if not host then return nil end
	host = host:lower()
	if host == "api.github.com" then
		return "api"
	elseif host == "raw.githubusercontent.com" or u:match("^https://github%.com/[^/]+/[^/]+/raw/") then
		return "raw"
	elseif host == "github.com" or host == "codeload.github.com" or host == "objects.githubusercontent.com" or host == "release-assets.githubusercontent.com" then
		return "release"
	end
	return nil
end

function rewrite_github_raw_jsdelivr(url, cdn_host)
	local u = trim(url or "")
	cdn_host = cdn_host or "cdn.jsdelivr.net"
	local owner, repo, ref, path = u:match("^https://raw%.githubusercontent%.com/([^/]+)/([^/]+)/refs/heads/([^/]+)/(.+)$")
	if not owner then
		owner, repo, ref, path = u:match("^https://raw%.githubusercontent%.com/([^/]+)/([^/]+)/refs/tags/([^/]+)/(.+)$")
	end
	if not owner then
		owner, repo, ref, path = u:match("^https://raw%.githubusercontent%.com/([^/]+)/([^/]+)/([^/]+)/(.+)$")
	end
	if not owner then
		owner, repo, ref, path = u:match("^https://github%.com/([^/]+)/([^/]+)/raw/refs/heads/([^/]+)/(.+)$")
	end
	if not owner then
		owner, repo, ref, path = u:match("^https://github%.com/([^/]+)/([^/]+)/raw/refs/tags/([^/]+)/(.+)$")
	end
	if not owner then
		owner, repo, ref, path = u:match("^https://github%.com/([^/]+)/([^/]+)/raw/([^/]+)/(.+)$")
	end
	if owner and repo and ref and path then
		local ref_part = (ref == "HEAD") and "" or ("@" .. ref)
		return string.format("https://%s/gh/%s/%s%s/%s", cdn_host, owner, repo, ref_part, path)
	end
	return nil
end

function get_github_direct_mirrors(url)
	local u = trim(url or "")
	local kind = classify_github_url(u)
	if not kind then return { u } end
	local list, seen = {}, {}
	local function add(cand)
		if cand and cand ~= "" and not seen[cand] then
			seen[cand] = true
			list[#list + 1] = cand
		end
	end
	local custom_m = trim(uci_get_c("@global_app[0]", "gh_mirror") or "")
	if custom_m ~= "" and custom_m:match("^https?://[%w%.%-_:%[%]]+") then
		add(custom_m:gsub("/+$", "") .. "/" .. u)
	end
	if kind == "raw" then
		add(rewrite_github_raw_jsdelivr(u, "cdn.jsdelivr.net"))
		add(rewrite_github_raw_jsdelivr(u, "fastly.jsdelivr.net"))
		add("https://gh-proxy.org/" .. u)
		add("https://cdn.gh-proxy.org/" .. u)
		add("https://ghproxy.net/" .. u)
		add("https://ghfast.top/" .. u)
		add(u)
	elseif kind == "api" then
		-- Note: ghfast.top rejects api.github.com with 403 Invalid input; pair gh-proxy.org / ghproxy.net with direct api.github.com
		add("https://gh-proxy.org/" .. u)
		add("https://ghproxy.net/" .. u)
		add(u)
	else
		add("https://gh-proxy.org/" .. u)
		add("https://cdn.gh-proxy.org/" .. u)
		add("https://ghproxy.net/" .. u)
		add("https://ghfast.top/" .. u)
		add(u)
	end
	return list
end

function has_active_outbound_proxy(boot_socks)
	if is_returnhome_mode() then
		return false, nil
	end
	local bs = trim(boot_socks or "")
	if bs ~= "" then
		return true, "boot_socks"
	end
	local gs = trim(get_cache_var("GLOBAL_SOCKS_server") or "")
	if gs ~= "" then
		return true, "global_socks"
	end
	if get_cache_var("ENABLED_DEFAULT_ACL") == "1" and (uci_get_c("@global[0]", "localhost_proxy") or "1") == "1" then
		return true, "tproxy"
	end
	return false, nil
end

local function build_fast_mirror_args(base_args)
	local out = {}
	local has_retry, has_ct = false, false
	for _, a in ipairs(base_args or {}) do
		local s = tostring(a)
		if s:match("^%-%-retry%s+%d+$") then
			out[#out + 1] = "--retry 1"
			has_retry = true
		elseif s:match("^%-%-connect%-timeout%s+%d+$") then
			out[#out + 1] = "--connect-timeout 3"
			has_ct = true
		else
			out[#out + 1] = a
		end
	end
	if not has_retry then out[#out + 1] = "--retry 1" end
	if not has_ct then out[#out + 1] = "--connect-timeout 3" end
	return out
end

function curl_github(url, file, args, opts)
	opts = opts or {}
	local u = trim(url or "")
	local boot_socks = trim(opts.boot_socks or "")
	local validate = opts.validate
	local out_path = file
	if not out_path and args then
		for _, a in ipairs(args) do
			local m = tostring(a):match("^%-o%s+(.+)$")
			if m then out_path = trim(m); break end
		end
	end
	local function clean_partial()
		if out_path and out_path ~= "" then
			remove(out_path)
		end
	end
	local function is_http_304(res)
		if not opts.allow_304 or type(res) ~= "string" then return false end
		local code = tonumber(res:match("(%d%d%d)%s*$"))
		return code == 304
	end
	local function strip_cond_args(arg_list)
		if type(arg_list) ~= "table" then return arg_list end
		local cleaned = {}
		for _, a in ipairs(arg_list) do
			local sa = tostring(a or ""):lower()
			if not sa:find("if%-none%-match:", 1, false) and not sa:find("if%-modified%-since:", 1, false) then
				cleaned[#cleaned + 1] = a
			end
		end
		return cleaned
	end
	local function is_ok(rc, res)
		if rc ~= 0 then return false end
		if is_http_304(res) then return true end
		if validate and not validate(res, out_path) then return false end
		return true
	end

	local gh_kind = classify_github_url(u)
	if not gh_kind then
		if boot_socks ~= "" and not is_returnhome_mode() then
			local p_args = clone(args or {})
			p_args[#p_args + 1] = "-x socks5h://" .. boot_socks
			local rc, res = curl_base(u, file, p_args)
			if is_ok(rc, res) then return rc, res end
			clean_partial()
		end
		return curl_auto(u, file, args)
	end

	-- 1. Overseas Return-to-China mode: router is overseas, always hit official GitHub directly via WAN (bypassing China tunnel)
	if is_returnhome_mode() then
		return curl_direct(u, file, args)
	end

	-- 2. Mainland Outbound mode with active proxy: connect directly to official GitHub through proxy first
	local proxy_on, proxy_via = has_active_outbound_proxy(boot_socks)
	if proxy_on then
		local rc, res
		if proxy_via == "boot_socks" then
			local p_args = clone(args or {})
			p_args[#p_args + 1] = "-x socks5h://" .. boot_socks
			rc, res = curl_base(u, file, p_args)
		elseif proxy_via == "global_socks" then
			rc, res = curl_proxy(u, file, args)
		else
			rc, res = curl_base(u, file, args)
		end
		if is_ok(rc, res) then
			return rc, res
		end
		clean_partial()
	end

	-- 3. Mainland Outbound mode without active proxy (or when active proxy node failed): cascade across curated direct mirrors
	local candidates = get_github_direct_mirrors(u)
	local base_mirror_args = strip_cond_args(args)
	local fast_args = (#candidates > 1) and build_fast_mirror_args(base_mirror_args) or base_mirror_args
	local last_rc, last_res = 1, ""
	for idx, cand in ipairs(candidates) do
		if idx > 1 then clean_partial() end
		last_rc, last_res = curl_direct(cand, file, fast_args)
		if is_ok(last_rc, last_res) then
			return last_rc, last_res
		end
	end
	clean_partial()
	return last_rc, last_res
end

function url(...)
	local url = string.format("admin/services/%s", appname)
	local args = { ... }
	for i, v in pairs(args) do
		if v ~= "" then
			url = url .. "/" .. v
		end
	end
	return require "luci.dispatcher".build_url(url)
end

function trim(s)
	if type(s) ~= "string" then return "" end
	local i, j = 1, #s
	while i <= j and s:byte(i) <= 32 do i = i + 1 end
	while j >= i and s:byte(j) <= 32 do j = j - 1 end
	if i > j then return "" end
	return s:sub(i, j)
end

-- 分割字符串
function split(full, sep)
	if full then
		full = full:gsub("%z", "") -- 这里不是很清楚 有时候结尾带个\0
		local off, result = 1, {}
		while true do
			local nStart, nEnd = full:find(sep, off)
			if not nEnd then
				local res = string.sub(full, off, string.len(full))
				if #res > 0 then -- 过滤掉 \0
					table.insert(result, res)
				end
				break
			else
				table.insert(result, string.sub(full, off, nStart - 1))
				off = nEnd + 1
			end
		end
		return result
	end
	return {}
end

function is_exist(table, value)
	for index, k in ipairs(table) do
		if k == value then
			return true
		end
	end
	return false
end

function repeat_exist(table, value)
	local count = 0
	for index, k in ipairs(table) do
		if k:find("-") and k == value then
			count = count + 1
		end
	end
	if count > 1 then
		return true
	end
	return false
end

function remove(...)
	for i = 1, select("#", ...) do
		local value = select(i, ...)
		if type(value) == "string" and #value > 0 and value ~= "/" and not value:find("[\r\n%z]") then
			if value:find("[%*%?%[]") then
				if value:find("^/tmp/kwall_") or value:find("^/tmp/etc/kwall") then
					local dir = fs.dirname(value)
					local pat = fs.basename(value)
					local lua_pat = "^" .. pat:gsub("([^%w_%-%*])", "%%%1"):gsub("%*", ".*") .. "$"
					local iter = fs.access(dir) and fs.dir(dir) or nil
					if type(iter) == "function" then
						for fn in iter do
							if fn ~= "." and fn ~= ".." and fn:match(lua_pat) then
								sys.call("rm -rf -- " .. util.shellquote(dir .. "/" .. fn))
							end
						end
					end
				end
			else
				local st = fs.lstat and fs.lstat(value) or fs.stat(value)
				if st then
					if st.type == "dir" then
						sys.call("rm -rf -- " .. util.shellquote(value))
					else
						pcall(fs.remove, value)
					end
				end
			end
		end
	end
end


function get_args(arg)
	local var = {}
	for i, arg_k in pairs(arg) do
		if i > 0 then
			local v = arg[i + 1]
			if v then
				if repeat_exist(arg, v) == false then
					var[arg_k] = v
				end
			end
		end
	end
	return var
end

function get_function_args(arg)
	local var = nil
	if arg and #arg > 1 then
		local param = {}
		for i = 2, #arg do
			param[#param + 1] = arg[i]
		end
		var = get_args(param)
	end
	return var
end


function is_json(str)
	if str and jsonc.parse(str) then
		return true
	end
	return false
end
datatypes.json = is_json

function is_timehhmm(str)
	local hour, minute = string.match(str, "^(%d?%d):(%d%d)$")
	if hour and minute then
		hour = tonumber(hour)
		minute = tonumber(minute)
		if hour >= 0 and hour <= 23 and minute >= 0 and minute <= 59 then
			return true
		end
	end
	return false
end
datatypes.timehhmm = is_timehhmm

function is_uuid(str)
	local pattern = "^%x%x%x%x%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%x%x%x%x%x%x%x%x$"
	return string.match(str, pattern) ~= nil
end
datatypes.uuid = is_uuid

PROBE_URL_OUTBOUND = "https://www.gstatic.com/generate_204"
PROBE_URL_RETURNHOME = "https://connect.rom.miui.com/generate_204"

function is_returnhome_mode()
	return uci_get_c("@global[0]", "network_mode") == "returnhome"
end

function get_probe_url()
	return is_returnhome_mode() and PROBE_URL_RETURNHOME or PROBE_URL_OUTBOUND
end



function is_ip(val)
	val = trim(val):lower()
	local str = val:match("%[(.-)%]") or val
	return datatypes.ipaddr(str) or false
end

function is_ipv6(val)
	val = trim(val):lower()
	local str = val:match("%[(.-)%]") or val
	return datatypes.ip6addr(str) or false
end

function is_local_ip(ip)
	ip = trim(ip):lower()
	ip = ip:gsub("^[%w%d]+://", "")   -- 去掉协议头
		:gsub("/.*$", "")          -- 去掉路径
		:gsub("^%[", ""):gsub("%]$", "") -- 去掉IPv6方括号
		:gsub(":%d+$", "")         -- 去掉端口
	return ip:match("^127%.") or ip:match("^10%.") or
		ip:match("^172%.1[6-9]%.") or ip:match("^172%.2[0-9]%.") or
		ip:match("^172%.3[0-1]%.") or ip:match("^192%.168%.") or
		ip == "::1" or ip:match("^f[cd]") or ip:match("^fe[89ab]")
end


function get_ipv6_only(val)
	local result = ""
	local inner = val:match("%[(.-)%]") or val
	if datatypes.ip6addr(inner) then
		result = inner
	end
	return result
end

function get_ipv6_full(val)
	local result = ""
	if is_ipv6(val) then
		result = val
		if not val:match("%[.-%]") then
			result = "[" .. result .. "]"
		end
	end
	return result
end




function sanitize_domain_entry(line)
	line = trim(tostring(line or ""))
	if line == "" or line:sub(1, 1) == "#" then
		return line
	end
	if line:find("^geosite[/:]") then
		local g = trim(line:sub(9))
		return (g ~= "") and ("geosite:" .. g) or ""
	end
	if line:find("^regexp:") then
		local r = trim(line:sub(8))
		return (r ~= "") and ("regexp:" .. r) or ""
	end
	if line:find("^keyword:") then
		local k = trim(line:sub(9))
		return (k ~= "") and ("keyword:" .. k) or ""
	end
	if line:find("^rule%-set:") or line:find("^rs:") then
		return line
	end
	local prefix = ""
	local body = line
	if body:find("^full:") then
		prefix = "full:"
		body = trim(body:sub(6))
	elseif body:find("^domain:") then
		prefix = "domain:"
		body = trim(body:sub(8))
	end
	if body:lower():find("^https?://") or body:find("/") then
		body = body:gsub("^[hH][tT][tT][pP][sS]?://", "")
		body = body:gsub("^[^/@]+@", "")
		body = body:gsub("[/%?#].*$", "")
		body = body:gsub(":%d+$", "")
	elseif body:find(":%d+$") and not body:find(":.*:") then
		body = body:gsub(":%d+$", "")
	end
	if prefix ~= "full:" then
		body = body:gsub("^%*%.", "")
	end
	body = body:gsub("^%.+", ""):gsub("%.+$", "")
	if body == "" then return "" end
	return prefix .. body
end

function iprange(val)
	if val then
		local ipStart, ipEnd = val:match("^([^/]+)-([^/]+)$")
		if (ipStart and datatypes.ip4addr(ipStart)) and (ipEnd and datatypes.ip4addr(ipEnd)) then
			return true
		end
	end
	return false
end

function get_domain_from_url(url)
	local domain = string.match(url, "//([^/]+)")
	if domain then
		return domain
	end
	return url
end

function is_auto_endpoint_node(e)
	if type(e) ~= "table" then return false end
	local p = (e.protocol or ""):lower()
	if e.type == "sing-box" or not e.type or e.type == "" then
		if p == "warp" and is_singbox_extended() then
			return (get_singbox_tags() or ""):find("with_wireguard", 1, true) ~= nil
		end
		if p == "masque" and is_singbox_extended() then
			return (get_singbox_tags() or ""):find("with_masque", 1, true) ~= nil
		end
	end
	return false
end

function parse_custom_outbound_json(raw_json, tag_val, detour_val, iface_val)
	local txt = trim(tostring(raw_json or ""))
	if txt == "" then return nil, nil, "empty_json" end
	local rendered = txt
		:gsub("{{%s*tag%s*}}", tostring(tag_val or "custom-out"))
		:gsub("{{%s*detour%s*}}", tostring(detour_val or ""))
		:gsub("{{%s*interface%s*}}", tostring(iface_val or ""))
	local parsed = jsonc.parse(rendered)
	if type(parsed) ~= "table" then
		return nil, nil, "invalid_json"
	end
	local primary = parsed
	if parsed[1] and type(parsed[1]) == "table" then
		primary = parsed[1]
	end
	if type(primary.type) ~= "string" or trim(primary.type) == "" then
		return nil, nil, "missing_type"
	end
	if type(validate_custom_outbound_schema) == "function" then
		local ok_sc, sc_err = validate_custom_outbound_schema(primary)
		if not ok_sc then
			return nil, nil, sc_err
		end
	end
	local endpoints = {}
	local seen_ep = {}
	local function scan_tbl(t)
		if type(t) ~= "table" then return end
		local srv = trim(tostring(t.server or t.address or ""))
		local prt = tonumber(t.server_port or t.port)
		if srv ~= "" and not srv:find("[{}%s]") and (is_ip(srv) or datatypes.hostname(srv)) then
			local key = srv:lower() .. ":" .. tostring(prt or 443)
			if not seen_ep[key] then
				seen_ep[key] = true
				endpoints[#endpoints + 1] = { server = srv, port = prt or 443 }
			end
		end
		for _, v in pairs(t) do
			if type(v) == "table" then scan_tbl(v) end
		end
	end
	scan_tbl(parsed)
	return primary, endpoints, nil
end

function has_valid_node_endpoint(e)
	if type(e) ~= "table" then return false end
	local p = tostring(e.protocol or "")
	if p:find("^_") then return false end
	if p == "custom_json" then
		local ob = parse_custom_outbound_json(e.custom_outbound_json)
		return ob ~= nil
	end
	if is_auto_endpoint_node(e) then return true end
	local port = e.port or e.hysteria2_hop
	local addr = trim(e.address or "")
	if port and tostring(port) ~= "" and addr ~= "" then
		if is_ip(addr) or datatypes.hostname(addr) then
			return true
		end
	end
	return false
end

local function format_singbox_proto_label(e)
	local protocol = tostring(e and e.protocol or "")
	if protocol == "vmess" then return "VMess"
	elseif protocol == "vless" then return "VLESS"
	elseif protocol == "shadowsocks" then return "SS"
	elseif protocol == "wireguard" then return (e.wireguard_amnezia == "1" and is_singbox_extended()) and "AWG" or "WG"
	elseif protocol == "warp" then return "WARP"
	elseif protocol == "masque" then return "MASQUE"
	elseif protocol == "hysteria2" then return "HY2"
	elseif protocol == "anytls" then return "AnyTLS"
	elseif protocol == "ssh" then return "SSH"
	elseif protocol == "custom_json" then return "JSON"
	else return (protocol:gsub("^%l", string.upper))
	end
end

function get_valid_nodes()
	if finded_com("sing-box") and not uci_get_c("simpleshunt") then
		local ok_su, su = pcall(require, "luci.kwall.util_simple_shunt")
		if ok_su and su and su.ensure_singleton_shunt then
			pcall(su.ensure_singleton_shunt)
		end
	end
	local nodes = {}
	local default_nodes = {}
	local other_nodes = {}
	local sb_ext = is_singbox_extended()
	uci_foreach_c("nodes", function(e)
		e.id = e[".name"]
		if e.type and e.remarks then
			local type_name = (e.type == "sing-box") and "Sing-Box" or e.type
			if e.protocol and (e.protocol == "_shunt" or e.protocol == "_iface" or e.protocol == "_urltest") then
				if e.protocol == "_shunt" then
					e["remark"] = trim(string.format("%s：[%s]", type_name, i18n.translate("Simple Shunt")))
				elseif e.protocol == "_urltest" and sb_ext and e.urltest_group_type == "fallback" then
					e["remark"] = trim(string.format("%s：[%s]", type_name .. " " .. i18n.translate("Fallback"), e.remarks))
				else
					e["remark"] = trim(string.format("%s：[%s]", type_name .. " " .. i18n.translatef(e.protocol), e.remarks))
				end
				e["node_type"] = "special"
				if not e.group or e.group == "" then
					default_nodes[#default_nodes + 1] = e
				else
					other_nodes[#other_nodes + 1] = e
				end
			elseif not (e.protocol and e.protocol:find("^_")) then
				if has_valid_node_endpoint(e) then
					if e.type == "sing-box" and e.protocol then
						type_name = type_name .. " " .. format_singbox_proto_label(e)
					end
						e["remark"] = trim(string.format("%s：[%s]", type_name, e.remarks))
					e.node_type = "normal"
					if not e.group or e.group == "" then
						default_nodes[#default_nodes + 1] = e
					else
						other_nodes[#other_nodes + 1] = e
					end
				end
			end
		end
	end)
	for i = 1, #default_nodes do nodes[#nodes + 1] = default_nodes[i] end
	for i = 1, #other_nodes do nodes[#nodes + 1] = other_nodes[i] end
	return nodes
end

function get_node_list()
	local node_list = {
		socks_list = {},
		normal_list = {},
	}
	uci_foreach_c("socks", function(s)
		if s.enabled == "1" and s.node and s.node ~= "default" then
			node_list.socks_list[#node_list.socks_list + 1] = {
				id = s[".name"],
				remark = i18n.translate("Socks Config") .. " [" .. s.port .. i18n.translate("Port") .. "]",
				group = "Socks"
			}
		end
	end)
	for k, e in ipairs(get_valid_nodes()) do
		if e.node_type == "normal" then
			node_list.normal_list[#node_list.normal_list + 1] = {
				id = e[".name"],
				remark = e["remark"],
				type = e["type"],
				chain_proxy = e["chain_proxy"],
				group = e["group"]
			}
		end
		if e.protocol and e.protocol:find("^_") then
			local proto = e.protocol:sub(2)
			if not node_list[proto .. "_list"] then
				node_list[proto .. "_list"] = {}
			end
			node_list[proto .. "_list"][#node_list[proto .. "_list"] + 1] = {
				id = e[".name"],
				remark = e["remark"],
				group = e["group"],
				o = e,
			}
		end
	end
	return node_list
end

function get_node_remarks(n)
	local remarks = ""
	if n then
		local type_name = (n.type == "sing-box") and "Sing-Box" or n.type
		if n.protocol and (n.protocol == "_shunt" or n.protocol == "_iface" or n.protocol == "_urltest") then
			if n.protocol == "_shunt" then
				remarks = trim("%s：[%s]" % {type_name, i18n.translate("Simple Shunt")})
			elseif n.protocol == "_urltest" and is_singbox_extended() and n.urltest_group_type == "fallback" then
				remarks = trim("%s：[%s]" % {type_name .. " " .. i18n.translate("Fallback"), n.remarks})
			else
				remarks = trim("%s：[%s]" % {type_name .. " " .. i18n.translatef(n.protocol), n.remarks})
			end
		else
			if n.type == "sing-box" and n.protocol then
				type_name = type_name .. " " .. format_singbox_proto_label(n)
			end
			remarks = trim("%s：[%s]" % {type_name, n.remarks})
		end
	end
	return remarks
end


function get_random_normal_node(exclude_id)
	local exclude_id_lookup = {}
	if type(exclude_id) == "table" then
		for i, v in ipairs(exclude_id) do
			exclude_id_lookup[v] = true
		end
	elseif type(exclude_id) == "string" then
		exclude_id_lookup[exclude_id] = true
	end
	local normal_list = {}
	for k, e in ipairs(get_valid_nodes()) do
		if e.node_type == "normal" and not exclude_id_lookup[e[".name"]] then
			normal_list[#normal_list + 1] = e
		end
	end
	if #normal_list > 0 then
		math.randomseed(os.time())
		local num = math.random(1, #normal_list)
		return normal_list[num]
	end
	return nil
end

local _RAND_ALPHANUM = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789"
local _rand_fallback_seeded = false

function gen_uuid()
	local raw = fs.readfile("/proc/sys/kernel/random/uuid")
	if raw and raw ~= "" then
		return trim(raw)
	end
	return trim(sys.exec("cat /proc/sys/kernel/random/uuid 2>/dev/null") or "")
end

function gen_random_char(length)
	length = tonumber(length) or 8
	if length < 1 then length = 8 end
	local out = {}
	local f = io.open("/dev/urandom", "rb")
	if f then
		while #out < length do
			local chunk = f:read((length - #out) * 2)
			if not chunk or #chunk == 0 then break end
			for i = 1, #chunk do
				local b = chunk:byte(i)
				if b < 248 then
					local idx = (b % 62) + 1
					out[#out + 1] = _RAND_ALPHANUM:sub(idx, idx)
					if #out >= length then break end
				end
			end
		end
		f:close()
	end
	if #out < length then
		if not _rand_fallback_seeded then
			local addr_seed = tonumber(tostring({}):match("0x(%x+)") or "0", 16) or 0
			math.randomseed((os.time() + addr_seed) % 2147483647)
			_rand_fallback_seeded = true
		end
		while #out < length do
			local idx = math.random(1, 62)
			out[#out + 1] = _RAND_ALPHANUM:sub(idx, idx)
		end
	end
	return table.concat(out)
end

function chmod_755(file)
	if file and file ~= "" then
		if not fs.access(file, "rwx", "rx", "rx") then
			fs.chmod(file, 755)
		end
	end
end


function finded_com(e)
	local bin = get_app_path(e)
	if not bin or bin == "" then return nil end
	if bin:sub(1, 1) == "/" then
		return fs.access(bin, "x") and bin or nil
	end
	return is_finded(bin) and finded(bin) or nil
end

function finded(e)
	local name = tostring(e or "")
	if name == "" or name:find("[^%w%.%_%-%+/]") then return "" end
	if name:sub(1, 1) == "/" then
		return fs.access(name, "x") and name or ""
	end
	for _, dir in ipairs({ "/usr/bin/", "/usr/sbin/", "/bin/", "/sbin/" }) do
		if fs.access(dir .. name, "x") then
			return dir .. name
		end
	end
	return trim(luci.sys.exec("command -v " .. util.shellquote(name) .. " 2>/dev/null | head -n1") or "")
end

function is_finded(e)
	return finded(e) ~= "" and true or false
end

function get_transparent_proxy_support()
	local modules = "\n" .. (fs.readfile("/proc/modules") or "")

	local function loaded(name)
		return modules:find("\n" .. name .. " ", 1, true) ~= nil
	end

	local nft = loaded("nft_redir") and loaded("nft_tproxy")
	if nft then
		return true, true
	end

	-- Keep both options visible when built-in kernel support cannot be verified.
	if not fs.access("/proc/config.gz") then
		return true, true
	end

	local config = "\n" .. (sys.exec("zcat /proc/config.gz 2>/dev/null") or "") .. "\n"
	local function available(module_name, config_name)
		return loaded(module_name) or config:find("\nCONFIG_" .. config_name .. "=y\n", 1, true) ~= nil
	end

	nft = nft or (available("nft_redir", "NFT_REDIR") and available("nft_tproxy", "NFT_TPROXY"))
	local has_ipv6 = nft and (loaded("nft_tproxy") or available("nf_tproxy_ipv6", "NF_TPROXY_IPV6"))
	return nft, has_ipv6
end

function clone(org)
	local function copy(org, res)
		for k,v in pairs(org) do
			if type(v) ~= "table" then
				res[k] = v;
			else
				res[k] = {};
				copy(v, res[k])
			end
		end
	end

	local res = {}
	copy(org, res)
	return res
end

function get_bin_version_cache(file, cmd, sb_tags)
	if file and file ~= "" and fs.access(file) then
		chmod_755(file)
		local stat = fs.stat(file)
		local cache_file
		if stat and stat.dev and stat.ino and stat.size and stat.mtime and stat.ctime then
			-- Use metadata to avoid hashing the entire binary on every lookup.
			cache_file = CACHE_PATH .. "/binver_" .. table.concat({stat.dev, stat.ino, stat.size, stat.mtime, stat.ctime}, "_")
			local cached = fs.readfile(cache_file)
			local version = cached and trim(cached:match("^[^\n]*"))
			if version and version ~= "" then
				if sb_tags then
					if cached:find("\n", 1, true) then
						return version, trim(cached:match("^[^\n]*\n([^\n]*)"))
					end
				else
					return version
				end
			end
		end
		local version, tags
		if sb_tags then
			local output = sys.exec(string.format("%s %s", util.shellquote(file), cmd))
			version = output:match("^sing%-box%s+version%s+(%S+)") or ""
			tags = trim(output:match("\nTags:[ \t]*([^\r\n]*)"))
		else
			version = trim(sys.exec(string.format("%s %s 2>/dev/null", util.shellquote(file), cmd)) or "")
		end
		if version and version ~= "" then
			if cache_file then
				fs.mkdirr(CACHE_PATH)
				fs.writefile(cache_file, sb_tags and (version .. "\n" .. tags .. "\n") or version)
			end
			if sb_tags then return version, tags end
			return version
		end
	end
	return ""
end

function get_app_path(app_name)
	if com[app_name] then
		return com[app_name].default_path
	end
end

function get_app_version(app_name, file)
	if com[app_name] and com[app_name].is_self_pkg then
		return get_version()
	end
	if not com[app_name] then return "" end
	if file == nil then file = get_app_path(app_name) end
	local version = get_bin_version_cache(file, com[app_name].cmd_version, app_name == "sing-box")
	return version
end

function get_singbox_tags()
	local file = get_app_path("sing-box")
	local _, tags = get_bin_version_cache(file, com["sing-box"].cmd_version, true)
	return tags or ""
end


function table_join(t, s)
	if not s then
		s = " "
	end
	local str = ""
	for index, value in ipairs(t) do
		str = str .. t[index] .. (index == #t and "" or s)
	end
	return str
end

SINGBOX_MIN_VERSION = "1.14.0"

function normalize_version(ver)
	return trim(tostring(ver or "")):gsub("^[vV]", "")
end

function check_singbox_version(ver)
	if ver == nil then
		ver = get_app_version("sing-box")
	end
	local clean = normalize_version(ver)
	if clean == "" then
		return false, ""
	end
	return compare_versions(clean, ">=", SINGBOX_MIN_VERSION), clean
end

function is_singbox_extended(ver)
	if ver == nil then
		ver = get_app_version("sing-box")
	end
	return tostring(ver or ""):lower():find("extended", 1, true) ~= nil
end

function get_singbox_version_alert_html()
	if not finded_com("sing-box") then
		return nil
	end
	local ok, cur_ver = check_singbox_version()
	if ok then
		return nil
	end
	local disp_ver = (cur_ver and cur_ver ~= "") and cur_ver or i18n.translate("Unknown")
	return string.format(
		'<div class="alert-message danger pw-inline-alert">' ..
		'<div class="pw-alert-body"><b>%s</b>：%s</div>' ..
		'<div class="pw-alert-actions"><a class="btn cbi-button cbi-button-action important" href="%s" style="text-decoration:none;">%s →</a></div>' ..
		'</div>',
		pcdata(i18n.translate("Sing-Box Version Too Low")),
		pcdata(i18n.translatef("Current Sing-Box version (%s) is below the minimum supported baseline (%s+). Sing-Box startup will abort with an error until upgraded.", disp_ver, SINGBOX_MIN_VERSION)),
		url("other") .. "?tab=maintain",
		pcdata(i18n.translate("System & Maintain"))
	)
end

function compare_versions(ver1, comp, ver2)
	local table = table

	ver1 = normalize_version(ver1)
	ver2 = normalize_version(ver2)

	local av1 = util.split(ver1, "[%.%-]", nil, true)
	local av2 = util.split(ver2, "[%.%-]", nil, true)

	local max = table.getn(av1)
	local n2 = table.getn(av2)
	if (max < n2) then max = n2 end

	local function version_part(value)
		local number = tonumber(value)
		if number then return number end
		local revision = type(value) == "string" and value:match("^[rR](%d+)$")
		return tonumber(revision) or 0
	end

	for i = 1, max, 1 do
		local s1 = version_part(av1[i] or 0)
		local s2 = version_part(av2[i] or 0)

		if comp == "~=" and (s1 ~= s2) then return true end
		if (comp == "<" or comp == "<=") and (s1 < s2) then return true end
		if (comp == ">" or comp == ">=") and (s1 > s2) then return true end
		if (s1 ~= s2) then return false end
	end

	return not (comp == "<" or comp == ">")
end

function parseURL(url_str, opaque)
	if type(url_str) ~= "string" then return nil end
	local res = {}

	-- 1. Get Scheme (http://)
	local rest = url_str
	local scheme, s_rest = url_str:match("^([%w%.%-%+]+)://(.*)$")
	if scheme then
		res.protocol = scheme
		rest = s_rest
	end

	-- Split the fragment first so a '?' inside it stays part of the fragment.
	-- Keep both fields raw and omit the leading '#' and '?'.
	local hash_pos = rest:find("#", 1, true)
	if hash_pos then
		res.hash = rest:sub(hash_pos + 1)
		rest = rest:sub(1, hash_pos - 1)
	end
	local search_pos = rest:find("?", 1, true)
	if search_pos then
		res.search = rest:sub(search_pos + 1)
		rest = rest:sub(1, search_pos - 1)
	end

	-- Some share links encode the payload as a whole, including any slashes.
	if opaque then
		res.payload = rest
		return res
	end

	-- 2. Get Authority (user:pass@host:port) and Path
	local authority, path = rest:match("^([^/]+)(.*)$")
	if not authority then return nil end
	if path ~= "" then
		res.pathname = path
	end

	-- 3. Process Auth info (user:pass@)
	-- Use [^@]+ to match the content before the leftmost @.
	local user_info, host_port = authority:match("^([^@]+)@(.+)$")
	if user_info then
		res.userinfo = user_info
		local u, p = user_info:match("^([^:]+):?(.*)$")
		res.username = u or ""
		res.password = p or ""
	else
		host_port = authority
	end

	-- 4. Handles Host and Port (IPv6 compatible)
	-- First look for square brackets [], if not found, then look for regular colons.
	local ipv6_host, ipv6_port = host_port:match("^%[(.+)%]:(%d+)$")
	if ipv6_host then
		res.hostname = ipv6_host
		res.port = tonumber(ipv6_port)
	else
		-- Check if it's an IPv6 address with parentheses but no port number: [2001:db8::1]
		local pure_ipv6 = host_port:match("^%[(.+)%]$")
		if pure_ipv6 then
			res.hostname = pure_ipv6
		else
			-- IPv4 or hostname match
			local h, p = host_port:match("^([^:]+):(%d+)$")
			if h and p then
				res.hostname = h
				res.port = tonumber(p)
			else
				res.hostname = host_port
			end
		end
	end

	res.host = host_port
	return res
end

KNOWN_PUBLIC_DNS_ANYCAST_IPS = {
	["cloudflare-dns.com"] = "1.1.1.1",
	["one.one.one.one"] = "1.1.1.1",
	["mozilla.cloudflare-dns.com"] = "1.1.1.1",
	["chrome.cloudflare-dns.com"] = "1.1.1.1",
	["security.cloudflare-dns.com"] = "1.1.1.2",
	["family.cloudflare-dns.com"] = "1.1.1.3",
	["dns.google"] = "8.8.8.8",
	["dns.google.com"] = "8.8.8.8",
	["dns64.dns.google"] = "8.8.8.8",
	["dns.quad9.net"] = "9.9.9.9",
	["dns9.quad9.net"] = "9.9.9.9",
	["dns10.quad9.net"] = "149.112.112.10",
	["dns11.quad9.net"] = "9.9.9.11",
	["doh.opendns.com"] = "146.112.41.2",
	["dns.opendns.com"] = "208.67.222.222",
	["dns.adguard-dns.com"] = "94.140.14.14",
	["dns.adguard.com"] = "94.140.14.14",
	["unfiltered.adguard-dns.com"] = "94.140.14.140",
	["family.adguard-dns.com"] = "94.140.14.15",
	["freedns.controld.com"] = "76.76.2.11",
	["p0.freedns.controld.com"] = "76.76.2.11",
	["p1.freedns.controld.com"] = "76.76.2.11",
	["p2.freedns.controld.com"] = "76.76.2.11",
	["p3.freedns.controld.com"] = "76.76.2.11",
	["dns.mullvad.net"] = "194.242.2.2",
	["dns.alidns.com"] = "223.5.5.5",
	["doh.pub"] = "1.12.12.12",
	["dot.pub"] = "1.12.12.12",
	["doh.360.cn"] = "101.226.4.6",
	["dot.360.cn"] = "101.226.4.6",
}

function resolve_known_dns_static_ip(host)
	local h = trim(tostring(host or "")):lower()
	if h == "" then return nil end
	return KNOWN_PUBLIC_DNS_ANYCAST_IPS[h]
end

function parseDoH(doh_str)
	doh_str = trim(doh_str)
	if doh_str == "" then return nil end

	local url_part, ip_part
	if doh_str:find(",", 1, true) then
		url_part, ip_part = doh_str:match("^([^,]+),(.+)$")
	else
		url_part = doh_str
	end

	local res = parseURL(url_part)
	if not res then return nil end

	res.url = url_part
	if ip_part and ip_part ~= "" and is_ip(ip_part) then
		res.hostip = ip_part
	elseif res.hostname and not is_ip(res.hostname) then
		local auto_ip = resolve_known_dns_static_ip(res.hostname)
		if auto_ip then
			res.hostip = auto_ip
			res.static_mapped = true
		end
	end

	return res
end

function detect_pkg_manager()
	if is_finded("apk") and (fs.access("/lib/apk/db/installed") or fs.access("/etc/apk/repositories") or fs.access("/etc/apk/repositories.d") or not is_finded("opkg")) then
		return "apk"
	elseif is_finded("opkg") then
		return "opkg"
	end
	return nil
end

local function parse_apk_name_ver(nv)
	nv = trim(tostring(nv or ""))
	if nv == "" then return nil, nil end
	local pkg, ver = nv:match("^(.-)%-(git%-%d.+%-r%d+)$")
	if not pkg then
		pkg, ver = nv:match("^(.-)%-(%d.+%-r%d+)$")
	end
	if not pkg then
		pkg, ver = nv:match("^(.-)%-(git%-%d[%w%.%_%+~%-]*)$")
	end
	if not pkg then
		pkg, ver = nv:match("^(.-)%-(%d[%w%.%_%+~%-]*)$")
	end
	return pkg, ver
end

local function resolve_singbox_pkg_name(pm, default_pkg)
	default_pkg = default_pkg or "sing-box"
	if pm == "opkg" then
		local owner = trim(sys.exec([[opkg search /usr/bin/sing-box 2>/dev/null | awk 'NR==1{print $1}']]) or "")
		if owner ~= "" then return owner end
		local inst = trim(sys.exec([[opkg list-installed 2>/dev/null | awk '$1=="sing-box" || $1 ~ /^sing-box-/{print $1; exit}']]) or "")
		if inst ~= "" then return inst end
		local cand = trim(sys.exec([[opkg list 2>/dev/null | awk '$1=="sing-box-extended" || $1=="sing-box-extended-lite" || $1=="sing-box"{print $1; exit}']]) or "")
		if cand ~= "" then return cand end
	elseif pm == "apk" then
		local lines = sys.exec("apk --no-network list -I 'sing-box*' 2>/dev/null") or ""
		for line in lines:gmatch("[^\r\n]+") do
			local first = line:match("^(%S+)")
			local p, _ = parse_apk_name_ver(first)
			if p and (p == "sing-box" or p:find("^sing%-box%-")) then
				return p
			end
		end
		local clines = sys.exec("apk list 'sing-box*' 2>/dev/null") or ""
		for line in clines:gmatch("[^\r\n]+") do
			local first = line:match("^(%S+)")
			local p, _ = parse_apk_name_ver(first)
			if p and (p == "sing-box" or p == "sing-box-extended" or p == "sing-box-extended-lite") then
				return p
			end
		end
	end
	return default_pkg
end

local function resolve_target_pkg_name(pm, app_name, cinfo)
	if app_name == "sing-box" then
		return resolve_singbox_pkg_name(pm, cinfo.pkg_name or app_name)
	end
	return cinfo.pkg_name or app_name
end

function get_installed_singbox_pkg_fast()
	local opkg_st = fs.readfile("/usr/lib/opkg/status")
	if opkg_st then
		for pkg in opkg_st:gmatch("\nPackage:%s*(sing%-box[%w%-_]*)") do
			return pkg
		end
		local first = opkg_st:match("^Package:%s*(sing%-box[%w%-_]*)")
		if first then return first end
	end
	local apk_st = fs.readfile("/lib/apk/db/installed")
	if apk_st then
		for pkg in apk_st:gmatch("\nP:(sing%-box[%w%-_]*)") do
			return pkg
		end
		local first = apk_st:match("^P:(sing%-box[%w%-_]*)")
		if first then return first end
	end
	return is_singbox_extended() and "sing-box-extended" or "sing-box"
end

local function clear_bin_version_caches()
	pcall(fs.remove, CACHE_PATH .. "/kwall_version")
	if fs.access(CACHE_PATH) then
		local iter = fs.dir(CACHE_PATH)
		if iter then
			for fname in iter do
				if fname:find("^binver_") then
					pcall(fs.remove, CACHE_PATH .. "/" .. fname)
				end
			end
		end
	end
end

local function is_bg_upd_locked(lock_path)
	local fd = nixio.open(lock_path, nixio.open_flags("rdwr", "creat"))
	if not fd then return false end
	local locked = false
	if fd:lock("tlock") then
		fd:lock("ulock")
	else
		locked = true
	end
	fd:close()
	return locked
end

local function write_bg_upd_state(state_path, tbl)
	tbl.ts = os.time()
	local tmp = state_path .. ".tmp"
	fs.writefile(tmp, jsonc.stringify(tbl))
	fs.move(tmp, state_path)
end

local PKGMGR_LOCK = LOCK_PREFIX .. "_pkgmgr.lock"
local PKGMGR_STATE = "/tmp/kwall_pkgmgr_state.json"
local PKGMGR_REQ = "/tmp/kwall_pkgmgr_req.json"
local PKGMGR_LOG = "/tmp/kwall_pkgmgr.log"

local function normalize_pkg_targets(raw_targets)
	local valid = { ["kwall"] = true, ["sing-box"] = true, ["chinadns-ng"] = true }
	local seen, out = {}, {}
	if type(raw_targets) == "string" then
		if raw_targets == "" or raw_targets == "all" then
			raw_targets = com.order
		else
			local lst = {}
			for tok in raw_targets:gmatch("[^,%s]+") do lst[#lst + 1] = tok end
			raw_targets = lst
		end
	elseif type(raw_targets) ~= "table" or #raw_targets == 0 then
		raw_targets = com.order
	end
	for _, k in ipairs(raw_targets) do
		if valid[k] and not seen[k] then
			seen[k] = true
			out[#out + 1] = k
		end
	end
	-- Keep kwall last so rpcd reload / LuCI cache flush happens after binary packages finish upgrading
	table.sort(out, function(a, b)
		if a == "kwall" and b ~= "kwall" then return false end
		if b == "kwall" and a ~= "kwall" then return true end
		return a < b
	end)
	return out
end

function to_pkg_check_batch(raw_targets, skip_refresh)
	local pm = detect_pkg_manager()
	if not pm then
		return { code = 1, error = i18n.translate("OpenWrt package manager (opkg / apk) not found.") }
	end
	local targets = normalize_pkg_targets(raw_targets)
	if #targets == 0 then
		return { code = 1, error = "No valid components specified" }
	end

	local lock_fd = nixio.open(PKGMGR_LOCK, nixio.open_flags("rdwr", "creat"))
	if not lock_fd or not lock_fd:lock("tlock") then
		if lock_fd then lock_fd:close() end
		return { code = 1, busy = true, error = i18n.translate("Package manager task is currently running, please wait.") }
	end

	local ok_res, res_or_err = pcall(function()
		local check_log = "/tmp/kwall_pkgmgr_check.log"
		local upd_rc = 0
		if not skip_refresh then
			if pm == "apk" then
				upd_rc = sys.call("apk update >" .. util.shellquote(check_log) .. " 2>&1")
			else
				upd_rc = sys.call("opkg update >" .. util.shellquote(check_log) .. " 2>&1")
			end
		end
		local err_tail = (upd_rc ~= 0) and trim(sys.exec("tail -n 3 " .. util.shellquote(check_log) .. " 2>/dev/null") or "") or ""
		pcall(fs.remove, check_log)

		local upg_map = {}
		if pm == "opkg" then
			for line in (sys.exec("opkg list-upgradable 2>/dev/null") or ""):gmatch("[^\r\n]+") do
				local p, nv = line:match("^(%S+)%s+%-%s+%S+%s+%-%s+(%S+)")
				if p and nv then upg_map[p] = nv end
			end
		else
			for line in (sys.exec("apk list -u 2>/dev/null") or ""):gmatch("[^\r\n]+") do
				local p, v = parse_apk_name_ver(line:match("^(%S+)"))
				if p and v then upg_map[p] = v end
			end
		end

		pcall(fs.remove, CACHE_PATH .. "/kwall_version")
		local items = {}
		local any_found = false

		for _, app_name in ipairs(targets) do
			local cinfo = com[app_name]
			local pkg_name = resolve_target_pkg_name(pm, app_name, cinfo)
			local q_pkg = util.shellquote(pkg_name)
			local installed_ver, candidate_ver = "", ""
			local upgradable_ver = upg_map[pkg_name] or ""

			if pm == "opkg" then
				installed_ver = trim(sys.exec("opkg list-installed " .. q_pkg .. " 2>/dev/null | awk -v p=" .. q_pkg .. " '$1==p{print $3; exit}'") or "")
				candidate_ver = trim(sys.exec("opkg list " .. q_pkg .. " 2>/dev/null | awk -v p=" .. q_pkg .. " '$1==p && $2==\"-\"{print $3; exit}'") or "")
			else
				for line in (sys.exec("apk --no-network list -I " .. q_pkg .. " 2>/dev/null") or ""):gmatch("[^\r\n]+") do
					local p, v = parse_apk_name_ver(line:match("^(%S+)"))
					if p == pkg_name and v then installed_ver = v; break end
				end
				for line in (sys.exec("apk list " .. q_pkg .. " 2>/dev/null") or ""):gmatch("[^\r\n]+") do
					local p, v = parse_apk_name_ver(line:match("^(%S+)"))
					if p == pkg_name and v then
						if candidate_ver == "" or compare_versions(candidate_ver, "<", v) then
							candidate_ver = v
						end
					end
				end
			end

			if installed_ver ~= "" or candidate_ver ~= "" then
				any_found = true
			end

			local local_bin_ver = trim(get_app_version(app_name) or "")
			local remote_ver = (upgradable_ver ~= "" and upgradable_ver)
				or (candidate_ver ~= "" and candidate_ver)
				or installed_ver
			local has_update = false
			if upgradable_ver ~= "" then
				has_update = true
			elseif installed_ver == "" and local_bin_ver == "" and remote_ver ~= "" then
				has_update = true
			elseif installed_ver ~= "" and candidate_ver ~= "" and installed_ver ~= candidate_ver and compare_versions(installed_ver, "<", candidate_ver) then
				has_update = true
			end

			local disp_remote = remote_ver
			if cinfo.is_self_pkg then
				disp_remote = (tostring(remote_ver or ""):gsub("%-r(%d+)$", "-%1"))
			end
			local disp_local = (local_bin_ver ~= "" and local_bin_ver)
				or (cinfo.is_self_pkg and (installed_ver:gsub("%-r(%d+)$", "-%1")) or installed_ver)

			items[app_name] = {
				pkg_name = pkg_name,
				installed = (installed_ver ~= "" or local_bin_ver ~= ""),
				has_update = has_update,
				local_version = disp_local,
				installed_pkg_version = installed_ver,
				remote_version = disp_remote,
				remote_pkg_version = remote_ver,
				feed_missing = (candidate_ver == "" and upgradable_ver == ""),
			}
		end

		if not any_found and upd_rc ~= 0 then
			return {
				code = 1,
				error = i18n.translate("Failed to refresh OpenWrt package feeds:") .. " " .. (err_tail ~= "" and err_tail or ("exit " .. tostring(upd_rc))),
			}
		end

		return {
			code = 0,
			pkg_manager = pm,
			feed_warn = (upd_rc ~= 0 and err_tail ~= "") and err_tail or nil,
			items = items,
		}
	end)

	lock_fd:lock("ulock")
	lock_fd:close()
	if not ok_res then
		return { code = 1, error = tostring(res_or_err) }
	end
	return res_or_err
end

function get_bg_pkg_batch_status()
	local st = jsonc.parse(fs.readfile(PKGMGR_STATE) or "{}")
	if type(st) ~= "table" or not st.status then
		return { code = 0, running = false, status = "idle", log = "" }
	end
	local locked = is_bg_upd_locked(PKGMGR_LOCK)
	if st.running and not locked and (os.time() - (tonumber(st.ts) or 0)) > 4 then
		st = jsonc.parse(fs.readfile(PKGMGR_STATE) or "{}") or st
		if st.running then
			st.running = false
			st.status = "error"
			st.error = st.error or i18n.translate("Background update process exited unexpectedly.")
		end
	end
	st.code = 0
	st.log = fs.access(PKGMGR_LOG) and trim(sys.exec("tail -n 18 " .. util.shellquote(PKGMGR_LOG) .. " 2>/dev/null") or "") or ""
	return st
end

function start_bg_pkg_batch_update(raw_targets, force)
	local pm = detect_pkg_manager()
	if not pm then
		return { code = 1, error = i18n.translate("OpenWrt package manager (opkg / apk) not found.") }
	end
	local targets = normalize_pkg_targets(raw_targets)
	if #targets == 0 then
		return { code = 1, error = "No valid components specified" }
	end
	if is_bg_upd_locked(PKGMGR_LOCK) then
		return get_bg_pkg_batch_status()
	end
	fs.writefile(PKGMGR_REQ, jsonc.stringify({
		targets = targets,
		force = (tostring(force or "") == "1" or force == true) and "1" or "0",
	}))
	fs.writefile(PKGMGR_LOG, os.date("%H:%M:%S ") .. "准备通过 " .. pm .. " 更新软件包 (" .. table.concat(targets, ", ") .. ")...\n")
	write_bg_upd_state(PKGMGR_STATE, {
		running = true,
		status = "running",
		targets = targets,
	})
	sys.call("(lua -e 'require(\"luci.kwall.api\").run_bg_pkg_batch_worker()') </dev/null >/dev/null 2>&1 &")
	return {
		code = 0,
		running = true,
		status = "running",
		targets = targets,
	}
end

function run_bg_pkg_batch_worker()
	local lock_fd = nixio.open(PKGMGR_LOCK, nixio.open_flags("rdwr", "creat"))
	if not lock_fd or not lock_fd:lock("tlock") then
		if lock_fd then lock_fd:close() end
		return
	end
	local function append_log(line)
		local f = io.open(PKGMGR_LOG, "a")
		if f then
			f:write(os.date("%H:%M:%S ") .. tostring(line or "") .. "\n")
			f:close()
		end
	end

	local ok_run, run_err = pcall(function()
		local req = jsonc.parse(fs.readfile(PKGMGR_REQ) or "{}") or {}
		pcall(fs.remove, PKGMGR_REQ)
		local targets = normalize_pkg_targets(req.targets)
		local is_force = (tostring(req.force or "") == "1")
		local pm = detect_pkg_manager()
		if not pm then
			write_bg_upd_state(PKGMGR_STATE, { running = false, status = "error", error = i18n.translate("OpenWrt package manager (opkg / apk) not found.") })
			return
		end

		local client_running = (sys.call('busybox pgrep -af "kwall/" >/dev/null 2>&1') == 0)
		local server_running = (sys.call('busybox pgrep -af "kwall_server/" >/dev/null 2>&1') == 0) or ((uci_get_s("global", "enable") or uci_get_s("@global[0]", "enable")) == "1")

		if pm == "opkg" then
			local has_lists = (trim(sys.exec("ls -A /var/opkg-lists /tmp/opkg-lists 2>/dev/null | head -n1") or "") ~= "")
			if not has_lists then
				append_log("正在刷新 OpenWrt 软件源 (opkg update)...")
				sys.call("opkg update >>" .. util.shellquote(PKGMGR_LOG) .. " 2>&1")
			end
		else
			append_log("正在刷新 OpenWrt 软件源 (apk update)...")
			sys.call("apk update >>" .. util.shellquote(PKGMGR_LOG) .. " 2>&1")
		end

		local updated_self = false
		local errors = {}

		for _, app_name in ipairs(targets) do
			local cinfo = com[app_name]
			local pkg_name = resolve_target_pkg_name(pm, app_name, cinfo)
			local q_pkg = util.shellquote(pkg_name)
			local cmd
			if pm == "opkg" then
				local is_inst = (trim(sys.exec("opkg list-installed " .. q_pkg .. " 2>/dev/null | awk -v p=" .. q_pkg .. " '$1==p{print $1; exit}'") or "") ~= "")
				if is_force then
					cmd = "opkg install --force-reinstall " .. q_pkg
				elseif is_inst then
					cmd = "opkg upgrade " .. q_pkg
				else
					cmd = "opkg install " .. q_pkg
				end
			else
				local is_inst = (sys.call("apk --no-network info -e " .. q_pkg .. " >/dev/null 2>&1") == 0)
				if is_force then
					cmd = is_inst and ("apk upgrade " .. q_pkg .. " && apk fix --reinstall " .. q_pkg) or ("apk add " .. q_pkg)
				elseif is_inst then
					cmd = "apk upgrade " .. q_pkg
				else
					cmd = "apk add " .. q_pkg
				end
			end

			append_log("执行: " .. cmd)
			local step_log = "/tmp/kwall_pkgmgr_step_" .. app_name .. ".log"
			local rc = sys.call("(" .. cmd .. ") >" .. util.shellquote(step_log) .. " 2>&1")
			local step_out = trim(fs.readfile(step_log) or "")
			if step_out ~= "" then
				append_log(step_out)
			end
			pcall(fs.remove, step_log)

			if rc ~= 0 then
				errors[#errors + 1] = pkg_name .. " (exit " .. tostring(rc) .. ")"
			elseif cinfo.is_self_pkg then
				updated_self = true
				local i18n_pkgs, seen_i18n = {}, {}
				local i18n_prefix = "luci-i18n-" .. appname .. "-"
				if pm == "opkg" then
					for line in (sys.exec("opkg list-installed " .. util.shellquote(i18n_prefix .. "*") .. " 2>/dev/null") or ""):gmatch("[^\r\n]+") do
						local ipkg = line:match("^(luci%-i18n%-[a-z0-9%-]+)%s")
						if ipkg and ipkg:find(i18n_prefix, 1, true) == 1 and not seen_i18n[ipkg] then
							seen_i18n[ipkg] = true
							i18n_pkgs[#i18n_pkgs + 1] = ipkg
						end
					end
				else
					for line in (sys.exec("apk --no-network list -I " .. util.shellquote(i18n_prefix .. "*") .. " 2>/dev/null") or ""):gmatch("[^\r\n]+") do
						local ipkg = parse_apk_name_ver(line:match("^(%S+)"))
						if ipkg and ipkg:find(i18n_prefix, 1, true) == 1 and not seen_i18n[ipkg] then
							seen_i18n[ipkg] = true
							i18n_pkgs[#i18n_pkgs + 1] = ipkg
						end
					end
				end
				table.sort(i18n_pkgs)
				for _, ipkg in ipairs(i18n_pkgs) do
					local q_ipkg = util.shellquote(ipkg)
					local icmd
					if pm == "opkg" then
						icmd = is_force and ("opkg install --force-reinstall " .. q_ipkg) or ("opkg upgrade " .. q_ipkg)
					else
						icmd = is_force and ("apk upgrade " .. q_ipkg .. " && apk fix --reinstall " .. q_ipkg) or ("apk upgrade " .. q_ipkg)
					end
					append_log("同步语言包: " .. icmd)
					local i_log = "/tmp/kwall_pkgmgr_step_" .. ipkg .. ".log"
					sys.call("(" .. icmd .. ") >" .. util.shellquote(i_log) .. " 2>&1")
					local i_out = trim(fs.readfile(i_log) or "")
					if i_out ~= "" then
						append_log(i_out)
					end
					pcall(fs.remove, i_log)
				end
			end
		end

		clear_bin_version_caches()
		del_cache_var("SINGBOX_CLASH_API")
		pcall(fs.remove, TMP_PATH .. "/hot_reload_snap.json")

		if updated_self then
			if fs.access("/etc/uci-defaults/luci-app-kwall") then
				sys.call("sh /etc/uci-defaults/luci-app-kwall >/dev/null 2>&1 && rm -f /etc/uci-defaults/luci-app-kwall")
			end
			sys.call("rm -f /tmp/luci-indexcache /tmp/luci-indexcache.* >/dev/null 2>&1; rm -rf /tmp/luci-modulecache/ >/dev/null 2>&1; /etc/init.d/rpcd reload >/dev/null 2>&1")
		end

		local versions = {}
		for _, k in ipairs(com.order) do
			versions[k] = trim(get_app_version(k) or "")
		end

		if #errors > 0 then
			local err_str = i18n.translate("OpenWrt package update failed:") .. " " .. table.concat(errors, ", ")
			append_log("✗ " .. err_str)
			write_bg_upd_state(PKGMGR_STATE, {
				running = false,
				status = "error",
				error = err_str,
				versions = versions,
			})
			return
		end

		local restart_delay = updated_self and "sleep 2; " or ""
		if client_running or uci_get_c("@global[0]", "enabled") == "1" or uci_get_c("@global[0]", "socks_enabled") == "1" then
			append_log("正在平滑重启 KWall 服务加载最新组件...")
			sys.call("(" .. restart_delay .. "/etc/init.d/kwall restart pkg_upgrade) </dev/null >/dev/null 2>&1 &")
		end
		if server_running then
			sys.call("(" .. restart_delay .. "/etc/init.d/kwall_server restart) </dev/null >/dev/null 2>&1 &")
		end

		append_log("✓ 软件包更新完成！")
		write_bg_upd_state(PKGMGR_STATE, {
			running = false,
			status = "ok",
			versions = versions,
		})
	end)

	if not ok_run then
		append_log("✗ " .. tostring(run_err))
		write_bg_upd_state(PKGMGR_STATE, {
			running = false,
			status = "error",
			error = tostring(run_err),
		})
	end
	lock_fd:lock("ulock")
	lock_fd:close()
end

function get_version()
	local version
	local version_file = CACHE_PATH .. "/kwall_version"
	if fs.access(version_file) then
		version = fs.readfile(version_file)
	else
		local pm = detect_pkg_manager()
		if pm == "opkg" then
			version = sys.exec("opkg list-installed luci-app-kwall 2>/dev/null | awk '$1==\"luci-app-kwall\"{print $3; exit}'")
		elseif pm == "apk" then
			for line in (sys.exec("apk --no-network list -I 'luci-app-kwall' 2>/dev/null") or ""):gmatch("[^\r\n]+") do
				local p, v = parse_apk_name_ver(line:match("^(%S+)"))
				if p == "luci-app-kwall" and v then version = v; break end
			end
		end
		version = trim(version or "")
		if version == "" then
			version = trim(sys.exec("opkg list-installed luci-app-kwall 2>/dev/null | awk '$1==\"luci-app-kwall\"{print $3; exit}'") or "")
			if version == "" then
				for line in (sys.exec("apk --no-network list -I 'luci-app-kwall' 2>/dev/null") or ""):gmatch("[^\r\n]+") do
					local p, v = parse_apk_name_ver(line:match("^(%S+)"))
					if p == "luci-app-kwall" and v then version = v; break end
				end
			end
		end
		if version ~= "" then
			fs.mkdirr(CACHE_PATH)
			fs.writefile(version_file, version)
		end
	end
	version = trim(version or "")
	-- Normalize APK's -rN release notation while retaining the release number.
	return (version:gsub("%-r(%d+)$", "-%1"))
end

function is_js_luci()
	return fs.stat("/www/luci-static/resources/uci.js", "type") == "reg"
end

function has_nonempty_list(val)
	if type(val) == "table" then
		for _, item in ipairs(val) do
			if trim(tostring(item or "")) ~= "" then return true end
		end
		return false
	elseif type(val) == "string" then
		return trim(val) ~= ""
	end
	return false
end

function compute_sub_filter_mode(discard_val, keep_val)
	local has_d = has_nonempty_list(discard_val)
	local has_k = has_nonempty_list(keep_val)
	if has_d and has_k then
		return "4"
	elseif has_d then
		return "1"
	elseif has_k then
		return "2"
	end
	return "0"
end

function set_default_cbi()
	local cbi = require "luci.cbi"
	--Map
	local Map = cbi.Map
	local default_init = Map.__init__
	local default_get = Map.get
	local default_set = Map.set
	local default_del = Map.del
	function Map.__init__(self, config, ...)
		if not config then config = c_config end
		if config == c_config and finded_com("sing-box") and not uci_get_c("simpleshunt") then
			local ok_su, su = pcall(require, "luci.kwall.util_simple_shunt")
			if ok_su and su and su.ensure_singleton_shunt then
				pcall(su.ensure_singleton_shunt)
			end
		end
		default_init(self, config, ...)
		self.api = require "luci.kwall.api"
		if is_js_luci() == true then
			self.apply_on_parse = false
			self.is_js_luci = true
		end
	end
	function Map.get(self, section, option)
		local real_sec = section and resolve_uci_section(self.uci, self.config, section, false) or section
		return default_get(self, real_sec, option)
	end
	function Map.set(self, section, option, value)
		local real_sec = section and resolve_uci_section(self.uci, self.config, section, true) or section
		return default_set(self, real_sec, option, value)
	end
	function Map.del(self, section, option)
		local real_sec = section and resolve_uci_section(self.uci, self.config, section, false) or section
		return default_del(self, real_sec, option)
	end
	function Map.foreach(self, stype, func)
		self.uci:foreach(self.config, stype, func)
	end
	function Map.template_path(self, template)
		return appname .. template
	end
	function Map.appendTemplate(self, template, data)
		local obj = cbi.Template(self:template_path(template))
		obj.map = self
		if data and next(data) then
			for k, v in pairs(data) do
				obj[k] = v
			end
		end
		self:append(obj)
		return obj
	end

	--AbstractSection
	local AbstractSection = cbi.AbstractSection
	function AbstractSection.appendTemplate(self, template, data)
		local obj = cbi.Template(self.map:template_path(template))
		obj.map = self.map
		obj.section = self
		if data and next(data) then
			for k, v in pairs(data) do
				obj[k] = v
			end
		end
		self:append(obj)
		return obj
	end

	--Table
	local Table = cbi.Table
	local default_table_init = Table.__init__
	function Table.__init__(self, form, ...)
		default_table_init(self, form, ...)
		self.map.api = form.api
	end

	--TextValue
	local TextValue = cbi.TextValue
	local default_tval_init = TextValue.__init__
	function TextValue.__init__(self, ...)
		default_tval_init(self, ...)
		self.template = appname .. "/cbi/tvalue"
	end

	--DynamicList
	local DynamicList = cbi.DynamicList
	function DynamicList.write(self, section, value)
		local new_t = {}
		if type(value) == "table" then
			new_t = table_remove_duplicates(value)
		else
			new_t = { value }
		end
		local new_val
		if self.cast == "string" then
			new_val = table.concat(new_t, " ")
		else
			new_val = new_t
		end
		return cbi.AbstractValue.write(self, section, new_val)
	end

	--HideValue (injected into both luci.cbi and caller CBI fenv to prevent cold-start nil crash)
	local HideValue = cbi.HideValue
	if not HideValue then
		HideValue = util.class(cbi.DummyValue)
		function HideValue.__init__(self, ...)
			cbi.DummyValue.__init__(self, ...)
			self.template = self.map:template_path("/cbi/hidevalue")
			self.value = "1"
		end
		cbi.HideValue = HideValue
	end
	local ok_env, caller_env = pcall(getfenv, 2)
	if ok_env and type(caller_env) == "table" and caller_env ~= _G then
		rawset(caller_env, "HideValue", HideValue)
	end
end

-- Preview overrides cfgvalue only for the current GET render; POST rebuilds controls against real UCI values.
function cbi_preview(option, key, choices)
	local http = require "luci.http"
	local section = option.section.section
	if http.getenv("REQUEST_METHOD") ~= "GET" or http.formvalue("cbi.submit") then
		return option:formvalue(section) or option:cfgvalue(section)
	end
	local value = http.formvalue("pw_" .. key)
	if type(value) == "string" and (not choices or choices[value]) then
		option.cfgvalue = function() return value end
		return value, true
	end
	return option:cfgvalue(section)
end

function cbi_preview_protocol(s, parent)
	local option = s.fields.protocol
	local choices = {}
	for _, key in ipairs(option.keylist or {}) do choices[key] = true end
	local protocol, preview = cbi_preview(option, "protocol", choices)
	if not choices[protocol] then protocol = option.keylist and option.keylist[1] or protocol end
	if parent and type(parent.val) == "table" then
		parent.val.protocol = protocol
	end
	return protocol, preview
end

function set_type_cbi(s)
	local cbi = require "luci.cbi"
	local s1 = s.parent
	function s.option(s_self, class, option, ...)
		local obj  = class(s_self.map, s_self, option, ...)
		obj.config_option = option
		obj.option_prefix = s_self.option_prefix
		obj.option = s_self.option_prefix .. option
		obj.cfgvalue = function(self, section)
			local v
			if self.rewrite_option then
				v = self.map:get(section, self.rewrite_option)
			else
				v = self.map:get(section, self.config_option)
			end
			if util.instanceof(self, cbi.MultiValue) then
				if v and self.cast == "table" then
					return table.concat(v, " ")
				end
			end
			return v
		end
		obj.write = function(self, section, value)
			if s1.fields["type"]:formvalue(s_self.section) == s_self.type_name then
				local new_val = value
				if util.instanceof(self, cbi.DynamicList) then
					local new_t = {}
					if type(value) == "table" then
						new_t = table_remove_duplicates(value)
					else
						new_t = { value }
					end
					if self.cast == "string" then
						new_val = table.concat(new_t, " ")
					else
						new_val = new_t
					end
				end
				if util.instanceof(self, cbi.MultiValue) then
					local new_t = {}
					if type(value) == "table" then
						new_t = table_remove_duplicates(value)
					else
						string.gsub(value, '[^' .. " " .. ']+', function(v)
							new_t[#new_t + 1] = v
						end)
					end
					if self.cast == "string" then
						new_val = table.concat(new_t, " ")
					else
						new_val = new_t
					end
				end
				if self.rewrite_option then
					self.map:set(section, self.rewrite_option, new_val)
				else
					self.map:set(section, self.config_option, new_val)
				end
			end
		end
		obj.remove = function(self, section)
			if s1.fields["type"]:formvalue(s_self.section) == s_self.type_name then
				if self.rewrite_option then
					self.map:del(section, self.rewrite_option)
				else
					self.map:del(section, self.config_option)
				end
			end
		end
		obj.deplist2json = function(self, section, deplist)
			local deps, i, d = { }
			if type(self.deps) == "table" then
				if not next(self.deps) then
					self:depends({ type = s.type_name })
				end
				local list = deplist or self.deps
				for i, d in ipairs(list) do
					if s.type_name and not d["type"] then
						d["type"] = s.type_name
					end
					local a, k, v = { }
					for k, v in pairs(d) do
						if k:find("!", 1, true) then
							a[k] = v
						elseif k:find("^", 1, true) then
							a[k:sub(2)] = v
						elseif k:find(".", 1, true) then
							a['cbid%s' % k] = v
						elseif s_self.fields[k] then
							a['cbid.%s.%s.%s' %{ self.config, section, s_self.fields[k].option }] = v
						else
							a['cbid.%s.%s.%s' %{ self.config, section, k }] = v
						end
					end
					deps[#deps+1] = a
				end
			end
			return util.serialize_json(deps)
		end
		s_self:append(obj)
		s_self.fields[option] = obj
		return obj
	end
end

function type_cbi_section(s, s2)
	if not s2.fields.protocol and s.fields and s.fields.type and type(s.fields.type.write) == "function" then
		local type_option = s.fields.type
		local write_type = type_option.write
		function type_option.write(self, section, value)
			if value == s2.type_name then
				self.map:del(section, "protocol")
			end
			return write_type(self, section, value)
		end
	end
	for i, v in ipairs(s2.children) do
		local o = s2.children[i]
		o.section = s
		s:append(o)
		s.fields[o.option] = o
	end
end

function return_map(map)
	local cbi = require "luci.cbi"
	local header = cbi.Template(appname .. "/cbi/header")
	header.map = map
	table.insert(map.children, 1, header)
	local footer = cbi.Template(appname .. "/cbi/footer")
	footer.map = map
	map:append(footer)
	return map
end

function get_std_domain(domain)
	domain = trim(domain)
	if domain == "" then return "" end
	-- 含 # → ""
	for i = 1, #domain do
		if domain:byte(i) == 35 then return "" end -- '#'
	end
	local len = #domain
	local si, ei = 1, len
	-- 去前缀 '.'
	while si <= len and domain:byte(si) == 46 do si = si + 1 end
	-- 去后缀 '.'
	while ei >= si and domain:byte(ei) == 46 do ei = ei - 1 end
	if si > ei then return "" end
	domain = domain:sub(si, ei)
	len = #domain
	-- 是否有 '*'
	local star = false
	for i = 1, len do
		if domain:byte(i) == 42 then star = true break end
	end
	if not star then return domain end
	-- 切割 label
	local parts, pstart = {}, 1
	for i = 1, len + 1 do
		local b = (i <= len) and domain:byte(i) or 46 -- '.' 作为结束
		if b == 46 then
			parts[#parts + 1] = domain:sub(pstart, i - 1)
			pstart = i + 1
		end
	end
	-- 从右向左找含 '*' ,并删除包含 '*' 的部分及其左边部分
	for i = #parts, 1, -1 do
		local s = parts[i]
		local has = false
		for j = 1, #s do
			if s:byte(j) == 42 then has = true break end
		end
		if has then
			if i == #parts then return "" end
			local out = parts[i + 1]
			for k = i + 2, #parts do
				out = out .. "." .. parts[k]
			end
			return out
		end
	end
	return domain
end

function format_go_time(input, default)
	input = input and trim(input)
	local N = 0
	if input and input:match("^%d+$") then
		N = tonumber(input)
	elseif input and input ~= "" then
		for value, unit in input:gmatch("(%d+)%s*([hms])") do
			value = tonumber(value)
			if unit == "h" then
				N = N + value * 3600
			elseif unit == "m" then
				N = N + value * 60
			elseif unit == "s" then
				N = N + value
			end
		end
	end
	if N <= 0 then
		return default or "0s"
	end
	local result = ""
	local h = math.floor(N / 3600)
	local m = math.floor(N % 3600 / 60)
	local s = N % 60
	if h > 0 then result = result .. h .. "h" end
	if m > 0 then result = result .. m .. "m" end
	if s > 0 or result == "" then result = result .. s .. "s" end
	return result
end

function match_node_rule(name, rule)
	if not name then return false end
	if not rule or rule == "" then return true end
	-- split rule by || into OR groups
	local function split_or(expr)
		local t = {}
		for part in (expr .. "||"):gmatch("(.-)%|%|") do
			part = trim(part)
			if part ~= "" then
				table.insert(t, part)
			end
		end
		return t
	end
	-- split rule by &&
	local function split_and(expr)
		local t = {}
		for part in (expr .. "&&"):gmatch("(.-)%&%&") do
			part = trim(part)
			if part ~= "" then
				table.insert(t, part)
			end
		end
		return t
	end
	-- match single condition
	local function match_cond(str, cond)
		if cond == "" then
			return true
		end
		-- exclude: !xxx
		if cond:sub(1, 1) == "!" then
			local k = cond:sub(2)
			if k == "" then return true end
			return not str:find(k, 1, true)
		end
		-- prefix: ^xxx
		if cond:sub(1, 1) == "^" then
			local k = cond:sub(2)
			return str:sub(1, #k) == k
		end
		-- suffix: xxx$
		if cond:sub(-1) == "$" then
			local k = cond:sub(1, -2)
			return str:sub(-#k) == k
		end
		-- contains
		return str:find(cond, 1, true) ~= nil
	end
	-- check if all conditions in AND group match
	local function match_and_group(str, group_expr)
		for _, cond in ipairs(split_and(group_expr)) do
			if not match_cond(str, cond) then
				return false
			end
		end
		return true
	end
	-- OR logic: return true if any group matches
	for _, group in ipairs(split_or(rule)) do
		if match_and_group(name, group) then
			return true
		end
	end
	return false
end

function get_batch_nodes(node)
	if type(node) ~= "table" then return {} end
	local raw_grp = node.node_group
	if type(raw_grp) == "table" then
		raw_grp = table.concat(raw_grp, " ")
	end
	raw_grp = trim(tostring(raw_grp or ""))
	local rule_str = trim(tostring(node.node_match_rule or ""))
	local safe_only = (tostring(node.urltest_safe_only or "0") == "1")
	local keep_top = tonumber(node.urltest_keep_top or "0") or 0
	if raw_grp == "" and rule_str == "" and not safe_only and keep_top <= 0 then
		return {}
	end
	local skip_info = (tostring(node.urltest_exclude_info or "1") ~= "0")
	local skip_mult = (tostring(node.urltest_exclude_mult or "0") == "1")
	local self_id = tostring(node[".name"] or node.id or "")

	local allowed_groups = nil
	if raw_grp ~= "" then
		allowed_groups = {}
		for g in raw_grp:gmatch("%S+") do
			local dg = trim(UrlDecode(g)):lower()
			if dg ~= "" then allowed_groups[dg] = true end
		end
		if not next(allowed_groups) then allowed_groups = nil end
	end

	local candidates = {}
	local seen = {}
	for idx, e in ipairs(get_valid_nodes()) do
		local eid = e[".name"]
		if eid and eid ~= self_id and not seen[eid]
			and e.node_type == "normal"
			and (not e.chain_proxy or e.chain_proxy == "" or e.chain_proxy == "warp") then
			local gn = ((e.group and e.group ~= "") and e.group or "default"):lower()
			if not allowed_groups or allowed_groups[gn] then
				local rmk = tostring(e.remarks or "")
				local sec_flag = safe_only and audit_node_security(e) or nil
				if (not skip_info or not is_failover_info_node(rmk))
					and (not skip_mult or not is_high_multiplier_node(rmk))
					and (not safe_only or not (sec_flag and sec_flag.risk ~= nil))
					and match_node_rule(rmk, rule_str) then
					seen[eid] = true
					candidates[#candidates + 1] = {
						id = eid,
						is_fav = (tostring(e.is_fav or "0") == "1"),
						orig_idx = idx,
					}
				end
			end
		end
	end

	-- Apply Keep-Top smart slimming with 3-Layer Cold-Boot Safety Lock:
	-- Layer 1: ★ favorite nodes always pinned first
	-- Layer 2: Fresh measured delays_cache ascending (skipping timed-out nodes when healthy ones exist)
	-- Layer 3: Cold-boot empty /tmp fallback -> preserves UCI order (already sorted fastest-first by r51 workflow)
	if keep_top > 0 and #candidates > keep_top then
		local dcache = read_delays_cache()
		local scache = read_stall_cache and read_stall_cache() or {}
		local now_ts = os.time() or 0
		local fav_list, ok_list, untested_list, fail_list = {}, {}, {}, {}
		for _, c in ipairs(candidates) do
			local d = dcache[c.id]
			local st = scache[c.id]
			local is_stalled = (type(st) == "table" and st.stalled == true and ((now_ts <= 0) or ((now_ts - (tonumber(st.ts) or 0)) <= 21600)))
			local fresh = (type(d) == "table") and ((now_ts <= 0) or ((now_ts - (tonumber(d.ts) or 0)) <= 86400))
			local ms = (not is_stalled and fresh and d.code == "ok" and tonumber(d.ms) and tonumber(d.ms) > 0) and tonumber(d.ms) or nil
			c.ms = ms
			if c.is_fav then
				fav_list[#fav_list + 1] = c
			elseif is_stalled then
				fail_list[#fail_list + 1] = c
			elseif ms then
				ok_list[#ok_list + 1] = c
			elseif fresh and d and d.code and d.code ~= "ok" then
				fail_list[#fail_list + 1] = c
			else
				untested_list[#untested_list + 1] = c
			end
		end
		table.sort(fav_list, function(a, b)
			if (a.ms or 999999) ~= (b.ms or 999999) then return (a.ms or 999999) < (b.ms or 999999) end
			return a.orig_idx < b.orig_idx
		end)
		table.sort(ok_list, function(a, b)
			if a.ms ~= b.ms then return a.ms < b.ms end
			return a.orig_idx < b.orig_idx
		end)
		local picked = {}
		local function push_up_to(lst)
			for _, item in ipairs(lst) do
				if #picked >= keep_top then return end
				picked[#picked + 1] = item.id
			end
		end
		push_up_to(fav_list)
		push_up_to(ok_list)
		push_up_to(untested_list)
		-- Only pull from failed nodes if fav + ok + untested together are empty (never return 0 nodes when candidates > 0!)
		if #picked == 0 then
			push_up_to(fail_list)
		end
		return picked
	end

	local out = {}
	for _, c in ipairs(candidates) do out[#out + 1] = c.id end
	return out
end

function has_node_cycle(start_id, draft_override)
	start_id = trim(tostring(start_id or ""))
	if start_id == "" then return false, nil end
	local all_nodes = {}
	uci_foreach_c("nodes", function(s)
		if s and s[".name"] then
			all_nodes[s[".name"]] = s
		end
	end)
	if type(draft_override) == "table" then
		local merged = clone(all_nodes[start_id] or {})
		for k, v in pairs(draft_override) do merged[k] = v end
		merged[".name"] = start_id
		all_nodes[start_id] = merged
	end

	local visited = {}
	local in_stack = {}
	local function dfs(nid)
		if not nid or nid == "" or nid == "nil" or nid == "default" then return false, nil end
		if in_stack[nid] then
			return true, nid
		end
		if visited[nid] then
			return false, nil
		end
		visited[nid] = true
		in_stack[nid] = true
		local nd = all_nodes[nid]
		if nd then
			local edges = {}
			if nd.protocol == "_urltest" then
				local children
				if nd.node_add_mode == "batch" then
					children = get_batch_nodes(nd)
				else
					children = nd.urltest_node
					if type(children) == "string" then
						local t = {}
						for w in children:gmatch("%S+") do t[#t + 1] = w end
						children = t
					end
				end
				if type(children) == "table" then
					for _, cid in ipairs(children) do edges[#edges + 1] = cid end
				end
			end
			if tostring(nd.chain_proxy or "") == "1" and nd.preproxy_node then
				edges[#edges + 1] = nd.preproxy_node
			elseif tostring(nd.chain_proxy or "") == "2" and nd.to_node then
				edges[#edges + 1] = nd.to_node
			end
			for _, target in ipairs(edges) do
				local cyc, hit = dfs(trim(tostring(target or "")))
				if cyc then
					in_stack[nid] = nil
					return true, hit
				end
			end
		end
		in_stack[nid] = nil
		return false, nil
	end
	return dfs(start_id)
end

local FAILOVER_INFO_KEYWORDS = {
	"剩余流量", "流量剩余", "可用流量", "套餐剩余",
	"套餐到期", "过期时间", "有效期至", "到期时间", "截止日期",
	"距离下次重置", "流量重置", "重置剩余", "官网", "网址",
	"群", "失联", "通知", "公告", "维护", "测试节点"
}

function is_failover_info_node(remarks)
	if type(remarks) ~= "string" or remarks == "" then return false end
	for _, kw in ipairs(FAILOVER_INFO_KEYWORDS) do
		if remarks:find(kw, 1, true) then
			return true
		end
	end
	local discard_list = uci_get_c("@global_subscribe[0]", "filter_discard_list")
	if type(discard_list) == "string" then discard_list = { discard_list } end
	if type(discard_list) == "table" then
		for _, row in ipairs(discard_list) do
			for kw in tostring(row or ""):gmatch("[^|]+") do
				if kw ~= "" and remarks:find(kw, 1, true) then
					return true
				end
			end
		end
	end
	return false
end

function is_high_multiplier_node(remarks)
	if type(remarks) ~= "string" or remarks == "" then return false end
	if remarks:find("高倍率", 1, true) then return true end
	local s = remarks:lower()
		:gsub("×", "x")
		:gsub("✕", "x")
		:gsub("✖", "x")
		:gsub("＊", "x")
		:gsub("x86_64", " ")
		:gsub("x86", " ")
		:gsub("x64", " ")
		:gsub("x32", " ")
	local padded = " " .. s .. " "

	-- 1. Suffix 'x': 2x, 2.5x, 5.0x, 10x (bounded by non-alphanumeric/dot)
	for pre, num, post in padded:gmatch("([^%w%.])(%d+%.?%d*)%s*x([^%w%.])") do
		local v = tonumber(num)
		if v and v >= 2 and v <= 100 then return true end
	end

	-- 2. Prefix 'x': x2, x3, x5, x10, x2.5 (bounded by non-alphanumeric/dot)
	for pre, num, post in padded:gmatch("([^%w%.])x%s*(%d+%.?%d*)([^%w%.])") do
		local v = tonumber(num)
		if v and v >= 2 and v <= 100 then return true end
	end

	-- 3. Chinese '倍' / '倍率': 2倍, 3倍, 5倍率, 倍率2, 倍率:5
	for pre, num in padded:gmatch("([^%w%.])(%d+%.?%d*)%s*倍") do
		local v = tonumber(num)
		if v and v >= 2 and v <= 100 then return true end
	end
	s = s:gsub("：", ":")
	for num in s:gmatch("倍率%s*:?%s*(%d+%.?%d*)") do
		local v = tonumber(num)
		if v and v >= 2 and v <= 100 then return true end
	end

	return false
end

function is_node_type_available(ntype)
	if ntype == "sing-box" or ntype == "Socks" or ntype == "Hysteria2" or ntype == "Naiveproxy" then
		return finded_com("sing-box") ~= nil
	end
	return false
end

function migrate_legacy_configs(custom_uci, custom_cfg_name, custom_srv_cfg_name)
	local cur = custom_uci or require("luci.model.uci").cursor()
	local cfg = custom_cfg_name or appname
	local srv_cfg = custom_srv_cfg_name or (appname .. "_server")
	local client_changed = false
	local server_changed = false
	local mig_nodes = 0
	local mig_socks = 0
	local mig_srv = 0

	-- 1. Client nodes: Hysteria2 / Naiveproxy -> native Sing-Box
	local valid_normal_nodes = {}
	cur:foreach(cfg, "nodes", function(s)
		local sid = s[".name"]
		if not sid then return end
		if s.type == "Hysteria2" then
			cur:set(cfg, sid, "type", "sing-box")
			cur:set(cfg, sid, "protocol", "hysteria2")
			cur:set(cfg, sid, "tls", "1")
			if s.fast_open == "1" then
				cur:set(cfg, sid, "tcp_fast_open", "1")
			end
			cur:delete(cfg, sid, "fast_open")
			client_changed = true
			mig_nodes = mig_nodes + 1
			valid_normal_nodes[sid] = true
		elseif s.type == "Naiveproxy" then
			cur:set(cfg, sid, "type", "sing-box")
			if s.protocol == "quic" then
				cur:set(cfg, sid, "naive_quic", "1")
			end
			cur:set(cfg, sid, "protocol", "naive")
			cur:set(cfg, sid, "tls", "1")
			client_changed = true
			mig_nodes = mig_nodes + 1
			valid_normal_nodes[sid] = true
		elseif s.type == "Socks" then
			cur:set(cfg, sid, "type", "sing-box")
			cur:set(cfg, sid, "protocol", "socks")
			for _, fk in ipairs({ "address", "port", "username", "password" }) do
				if (not s[fk] or s[fk] == "") and s["socks_" .. fk] and s["socks_" .. fk] ~= "" then
					cur:set(cfg, sid, fk, s["socks_" .. fk])
				end
				cur:delete(cfg, sid, "socks_" .. fk)
			end
			client_changed = true
			mig_nodes = mig_nodes + 1
			valid_normal_nodes[sid] = true
		else
			local proto = tostring(s.protocol or "")
			if proto:sub(1, 1) ~= "_" then
				valid_normal_nodes[sid] = true
			end
		end
		if s.mux_type == "rmux" then
			cur:set(cfg, sid, "mux_type", "h2mux")
			client_changed = true
		end
		if s.shadowtls == "1" and s.shadowtls_version ~= "3" then
			cur:set(cfg, sid, "shadowtls_version", "3")
			client_changed = true
		end
		if s.hysteria2_obfs_type == "gecko" then
			cur:delete(cfg, sid, "hysteria2_obfs_type")
			cur:delete(cfg, sid, "hysteria2_obfs_password")
			client_changed = true
		end
		for _, obs_k in ipairs({
			"alter_id", "global_padding", "authenticated_length",
			"plugin_enabled", "plugin", "plugin_opts",
			"tcp_guise", "tcp_guise_http_host", "tcp_guise_http_path",
			"mkcp_guise", "mkcp_mtu", "mkcp_seed", "mkcp_tti",
			"mkcp_uplinkCapacity", "mkcp_downlinkCapacity", "mkcp_congestion",
			"mkcp_readBufferSize", "mkcp_writeBufferSize",
			"quic_security", "quic_key", "quic_guise",
			"hysteria2_realms", "hysteria2_realm_url", "hysteria2_realm_stun", "hysteria2_realm_upnp",
			"hysteria2_obfs_MinPacketSize", "hysteria2_obfs_MaxPacketSize",
		}) do
			if s[obs_k] ~= nil then
				cur:delete(cfg, sid, obs_k)
				client_changed = true
			end
		end
	end)

	-- 2. Global subscribe legacy core preference cleanup
	cur:foreach(cfg, "global_subscribe", function(gs)
		local sid = gs[".name"]
		for _, k in ipairs({ "default_core_type", "hysteria2_type", "ss_type", "trojan_type", "vmess_type", "vless_type", "other_type" }) do
			local v = cur:get(cfg, sid, k)
			if v ~= nil then
				cur:delete(cfg, sid, k)
				client_changed = true
			end
		end
	end)

	-- 3. Global app obsolete binary path cleanup
	cur:foreach(cfg, "global_app", function(ga)
		local sid = ga[".name"]
		if cur:get(cfg, sid, "hysteria_file") ~= nil then
			cur:delete(cfg, sid, "hysteria_file")
			client_changed = true
		end
	end)

	-- 3a. Global legacy chinadns_ng_default_tag 'smart' -> canonical 'none' & retired custom_list toggle cleanup
	cur:foreach(cfg, "global", function(gl)
		local sid = gl[".name"]
		if not sid then return end
		if gl.chinadns_ng_default_tag == "smart" then
			cur:set(cfg, sid, "chinadns_ng_default_tag", "none")
			client_changed = true
		end
		for _, lk in ipairs({ "use_direct_list", "use_proxy_list", "use_block_list" }) do
			if gl[lk] == "0" then
				cur:delete(cfg, sid, lk)
				client_changed = true
			end
		end
		if cur:get(cfg, sid, "hide_from_luci") ~= nil then
			cur:delete(cfg, sid, "hide_from_luci")
			client_changed = true
		end
	end)

	-- 3b. Global forwarding legacy default COMMON_TCP_PORTS (split mail ports 465,587,993,995 out of Common Use)
	cur:foreach(cfg, "global_forwarding", function(gf)
		local sid = gf[".name"]
		if sid and gf.tcp_redir_ports == "22,25,53,80,143,443,465,587,853,873,993,995,5222,8080,8443,9418" then
			cur:set(cfg, sid, "tcp_redir_ports", "22,25,53,80,143,443,853,873,5222,8080,8443,9418")
			client_changed = true
		end
	end)

	-- 3c. r75/r77 procd, scheduled auto-restart & 2-tier FakeDNS convergence cleanup
	cur:foreach(cfg, "global_delay", function(gd)
		local sid = gd[".name"]
		if not sid then return end
		for _, dk in ipairs({ "start_daemon", "start_service", "restart_week_mode", "restart_time_mode", "restart_interval_mode" }) do
			if cur:get(cfg, sid, dk) ~= nil then
				cur:delete(cfg, sid, dk)
				client_changed = true
			end
		end
	end)
	local shunt_had_fakedns = false
	cur:foreach(cfg, "nodes", function(nd)
		local sid = nd[".name"]
		if sid and cur:get(cfg, sid, "default_fakedns") ~= nil then
			cur:delete(cfg, sid, "default_fakedns")
			client_changed = true
		end
		if nd.protocol == "_shunt" and nd.fakedns == "1" then
			shunt_had_fakedns = true
		end
	end)
	if shunt_had_fakedns then
		cur:foreach(cfg, "global", function(gl)
			local gsid = gl[".name"]
			if gsid and cur:get(cfg, gsid, "remote_fakedns") == nil then
				cur:set(cfg, gsid, "remote_fakedns", "1")
				client_changed = true
			end
		end)
	end
	cur:foreach(cfg, "simple_shunt_rule", function(sr)
		local sid = sr[".name"]
		if sid and cur:get(cfg, sid, "fakedns") ~= nil then
			cur:delete(cfg, sid, "fakedns")
			client_changed = true
		end
	end)

	-- 4. Per-Socks legacy enable_autoswitch -> native Sing-Box _urltest fallback group
	local socks_obsolete_keys = {
		"enable_autoswitch", "autoswitch_backup_node", "backup_node_add_mode",
		"backup_node_group", "backup_node_match_rule", "autoswitch_restore_switch",
		"autoswitch_testing_time", "autoswitch_connect_timeout", "autoswitch_retry_num",
		"autoswitch_exclude_info", "autoswitch_exclude_mult",
	}
	local pending_ut_groups = {}
	cur:foreach(cfg, "socks", function(sk)
		local sid = sk[".name"]
		if not sid then return end
		if tostring(sk.enable_autoswitch or "0") == "1" then
			local cands = {}
			local seen = {}
			local function add_cand(nid)
				nid = trim(tostring(nid or ""))
				if nid ~= "" and nid ~= "default" and nid ~= "nil" and valid_normal_nodes[nid] and not seen[nid] then
					seen[nid] = true
					cands[#cands + 1] = nid
				end
			end
			add_cand(sk.node)
			local bks = sk.autoswitch_backup_node
			if type(bks) == "table" then
				for _, b in ipairs(bks) do add_cand(b) end
			elseif type(bks) == "string" then
				for b in bks:gmatch("%S+") do add_cand(b) end
			end
			if #cands >= 2 then
				local raw_int = trim(tostring(sk.autoswitch_testing_time or "30"))
				if raw_int == "" then raw_int = "30s"
				elseif raw_int:match("^%d+$") then raw_int = raw_int .. "s" end
				pending_ut_groups[#pending_ut_groups + 1] = {
					socks_id = sid,
					ut_id = "ut_socks_" .. sid:gsub("[^%w_]", "_"),
					port = tostring(sk.port or sid),
					cands = cands,
					interval = raw_int,
				}
			elseif #cands == 1 then
				cur:set(cfg, sid, "node", cands[1])
			end
			mig_socks = mig_socks + 1
		end
		for _, k in ipairs(socks_obsolete_keys) do
			if sk[k] ~= nil then
				cur:delete(cfg, sid, k)
				client_changed = true
			end
		end
	end)

	for _, g in ipairs(pending_ut_groups) do
		cur:section(cfg, "nodes", g.ut_id, {
			type = "sing-box",
			protocol = "_urltest",
			remarks = "Socks " .. g.port .. " Auto",
			urltest_group_type = "fallback",
			urltest_node = g.cands,
			urltest_interval = g.interval,
		})
		cur:set(cfg, g.socks_id, "node", g.ut_id)
		client_changed = true
	end

	-- 4b. Heal orphan subscription nodes stranded under URL-host / placeholder group after profile-title auto-rename
	local sub_remarks_map = {}
	local placeholder_to_real_rmk = {}
	local sub_cnt = 0
	cur:foreach(cfg, "subscribe_list", function(sc)
		local s_rmk = trim(tostring(sc.remark or ""))
		if s_rmk ~= "" then
			sub_cnt = sub_cnt + 1
			sub_remarks_map[s_rmk:lower()] = s_rmk
			local uhost = tostring(sc.url or ""):match("^https?://([^/%?:]+)") or ""
			if uhost ~= "" and uhost:lower() ~= s_rmk:lower() then
				placeholder_to_real_rmk[uhost:lower()] = s_rmk
			end
		end
	end)
	if sub_cnt > 0 then
		if sub_cnt == 1 then
			local only_rmk = next(sub_remarks_map) and sub_remarks_map[next(sub_remarks_map)] or nil
			if only_rmk then
				placeholder_to_real_rmk["remote profile"] = placeholder_to_real_rmk["remote profile"] or only_rmk
				placeholder_to_real_rmk["订阅1"] = placeholder_to_real_rmk["订阅1"] or only_rmk
			end
		end
		-- Remove any placeholder keys that actually belong to a live subscription remark
		for ph_k, _ in pairs(placeholder_to_real_rmk) do
			if sub_remarks_map[ph_k] then
				placeholder_to_real_rmk[ph_k] = nil
			end
		end
		if next(placeholder_to_real_rmk) then
			local real_grp_by_rmk = {}
			local real_grp_count = {}
			local orphan_nodes = {}
			cur:foreach(cfg, "nodes", function(nd)
				local nid = nd[".name"]
				local grp = trim(tostring(nd.group or ""))
				local gl = grp:lower()
				if nid and tostring(nd.add_mode or "") == "2" and grp ~= "" then
					if sub_remarks_map[gl] then
						real_grp_count[gl] = (real_grp_count[gl] or 0) + 1
						if nd.remarks and nd.remarks ~= "" then
							real_grp_by_rmk[gl .. "\0" .. tostring(nd.remarks)] = nid
						end
					elseif placeholder_to_real_rmk[gl] then
						orphan_nodes[#orphan_nodes + 1] = { id = nid, sec = nd, real_rmk = placeholder_to_real_rmk[gl] }
					end
				end
			end)
			if #orphan_nodes > 0 then
				local remap_id = {}
				for _, item in ipairs(orphan_nodes) do
					local target_rmk = item.real_rmk
					local t_gl = target_rmk:lower()
					if (real_grp_count[t_gl] or 0) == 0 then
						-- Target subscription has 0 nodes (Screenshot 1 state): re-attach orphan node in place!
						cur:set(cfg, item.id, "group", target_rmk)
						client_changed = true
					else
						-- Target subscription already has nodes (Screenshot 2 state): carry over fav/locks, remap refs & delete ghost duplicate
						local twin_id = item.sec.remarks and real_grp_by_rmk[t_gl .. "\0" .. tostring(item.sec.remarks)] or nil
						if twin_id then
							remap_id[item.id] = twin_id
							if item.sec.is_fav == "1" then cur:set(cfg, twin_id, "is_fav", "1") end
						end
						if not (item.sec.user_edited and item.sec.user_edited ~= "" and not twin_id) then
							cur:delete(cfg, item.id)
							client_changed = true
						else
							cur:set(cfg, item.id, "group", target_rmk)
							client_changed = true
						end
					end
				end
				if next(remap_id) then
					cur:foreach(cfg, "global", function(g)
						local gid = g[".name"]
						if gid then
							if g.node and remap_id[g.node] then cur:set(cfg, gid, "node", remap_id[g.node]) end
							if g.udp_node and remap_id[g.udp_node] then cur:set(cfg, gid, "udp_node", remap_id[g.udp_node]) end
						end
					end)
					cur:foreach(cfg, "simple_shunt_rule", function(sr)
						if sr[".name"] and sr.node and remap_id[sr.node] then
							cur:set(cfg, sr[".name"], "node", remap_id[sr.node])
						end
					end)
				end
			end
		end
	end

	if client_changed then
		cur:save(cfg)
		cur:commit(cfg)
	end

	-- 5. Server-side users: Hysteria2 -> Sing-Box hysteria2 inbound
	local ok_srv = pcall(function()
		cur:foreach(srv_cfg, "user", function(u)
			local uid = u[".name"]
			if uid and u.type == "Hysteria2" then
				cur:set(srv_cfg, uid, "type", "sing-box")
				cur:set(srv_cfg, uid, "protocol", "hysteria2")
				cur:set(srv_cfg, uid, "tls", "1")
				server_changed = true
				mig_srv = mig_srv + 1
			end
		end)
	end)
	if ok_srv and server_changed then
		cur:save(srv_cfg)
		cur:commit(srv_cfg)
	end

	return {
		client_changed = client_changed,
		server_changed = server_changed,
		migrated_nodes = mig_nodes,
		migrated_socks = mig_socks,
		migrated_server = mig_srv,
	}
end

function get_first_normal_node(exclude_id, prefer_groups)
	local exclude_id_lookup = {}
	if type(exclude_id) == "table" then
		for _, v in ipairs(exclude_id) do
			exclude_id_lookup[v] = true
		end
	elseif type(exclude_id) == "string" and exclude_id ~= "" then
		exclude_id_lookup[exclude_id] = true
	end
	local avail_cache = {}
	local valid_nodes = get_valid_nodes()
	local function pick_from(only_preferred)
		local fallback = nil
		local high_mult_fallback = nil
		for _, e in ipairs(valid_nodes) do
			if e.node_type == "normal" and not exclude_id_lookup[e[".name"]]
				and (not only_preferred or (e.group and prefer_groups[e.group:lower()])) then
				local t = e.type or ""
				if avail_cache[t] == nil then
					avail_cache[t] = is_node_type_available(t)
				end
				if avail_cache[t] then
					if not fallback then
						fallback = e
					end
					local addr = trim(e.address or "")
					local rmk = e.remarks or ""
					if (is_auto_endpoint_node(e) or (addr ~= "" and addr ~= "127.0.0.1" and addr ~= "0.0.0.0" and addr ~= "::" and addr ~= "::1")) and not is_failover_info_node(rmk) then
						if not is_high_multiplier_node(rmk) then
							return e
						elseif not high_mult_fallback then
							high_mult_fallback = e
						end
					end
				end
			end
		end
		return high_mult_fallback or fallback
	end
	if type(prefer_groups) == "table" and next(prefer_groups) then
		local hit = pick_from(true)
		if hit then return hit end
	end
	return pick_from(false)
end


function resolve_failover_main_node()
	local gnode = uci_get_c("@global[0]", "node")
	if not gnode or gnode == "" then
		return nil, "none", nil
	end
	local sec = uci_get_c(gnode)
	if not sec or sec[".type"] ~= "nodes" then
		return nil, "unsupported", gnode
	end
	local proto = sec.protocol or ""
	if proto == "_shunt" then
		local def_node = sec.default_node
		if not def_node or def_node == "" then
			def_node = require("luci.kwall.util_simple_shunt").get_effective_default_node(sec)
		end
		if not def_node or def_node == "" or def_node:find("^_") then
			return nil, "shunt_no_default", gnode
		end
		local def_sec = uci_get_c(def_node)
		if not def_sec or def_sec[".type"] ~= "nodes" or (def_sec.protocol and def_sec.protocol:find("^_")) then
			return nil, "shunt_unsupported_default", gnode
		end
		return def_node, "shunt", gnode
	elseif proto:find("^_") then
		return nil, "special", gnode
	end
	return gnode, "global", nil
end

local function is_placeholder_node_addr(addr)
	addr = trim(addr or "")
	return addr == "" or addr == "127.0.0.1" or addr == "0.0.0.0" or addr == "::" or addr == "::1"
end

function get_failover_backup_nodes_list(main_node, include_main)
	main_node = main_node or get_cache_var("FAILOVER_MAIN_NODE")
	if not main_node or main_node == "" then
		main_node = resolve_failover_main_node()
	end
	local strategy = uci_get_c("@global[0]", "failover_strategy") or "optimal"
	local mode = uci_get_c("@global[0]", "failover_mode") or "auto"
	local exclude_info = (uci_get_c("@global[0]", "failover_exclude_info") or "1") == "1"
	local exclude_mult = (uci_get_c("@global[0]", "failover_exclude_mult") or "1") == "1"
	local valid_nodes = get_valid_nodes()
	local valid_map = {}
	local avail_cache = {}
	for _, e in ipairs(valid_nodes) do
		if e.node_type == "normal" then
			local t = e.type or ""
			if avail_cache[t] == nil then
				avail_cache[t] = is_node_type_available(t)
			end
			if avail_cache[t] then
				valid_map[e.id] = e
			end
		end
	end

	local raw = {}
	local high_mult_raw = {}
	local function accept_auto_or_batch(e)
		if not e or not valid_map[e.id] then return end
		if not is_auto_endpoint_node(e) and is_placeholder_node_addr(e.address) then return end
		local rmk = e.remarks or e.remark or ""
		if exclude_info and is_failover_info_node(rmk) then return end
		if exclude_mult and is_high_multiplier_node(rmk) then
			if include_main or e.id ~= main_node then
				high_mult_raw[#high_mult_raw + 1] = e.id
			end
			return
		end
		raw[#raw + 1] = e.id
	end

	if mode == "manual" then
		local list = uci_get_c("@global[0]", "failover_backup_nodes") or {}
		if type(list) == "string" then list = { list } end
		for _, nid in ipairs(list) do
			if valid_map[nid] then
				raw[#raw + 1] = nid
			end
		end
	elseif mode == "batch" then
		local ng = uci_get_c("@global[0]", "failover_node_group")
		if type(ng) == "table" then ng = table.concat(ng, " ") end
		local rule = uci_get_c("@global[0]", "failover_match_rule")
		if ng and trim(ng) ~= "" then
			local batch = get_batch_nodes({
				node_group = ng,
				node_match_rule = rule,
			})
			for _, nid in ipairs(batch or {}) do
				accept_auto_or_batch(valid_map[nid])
			end
		else
			for _, e in ipairs(valid_nodes) do
				if valid_map[e.id] and (not e.chain_proxy or e.chain_proxy == "") and match_node_rule(e.remarks or "", rule) then
					accept_auto_or_batch(e)
				end
			end
		end
	else
		for _, e in ipairs(valid_nodes) do
			accept_auto_or_batch(e)
		end
	end

	if mode ~= "manual" and strategy ~= "optimal" then
		local has_non_high = false
		for _, nid in ipairs(raw) do
			if include_main or nid ~= main_node then
				has_non_high = true
				break
			end
		end
		if not has_non_high and #high_mult_raw > 0 then
			raw = high_mult_raw
		end
	end

	local fav_first = (uci_get_c("@global[0]", "failover_fav_first") == "1")
	local fav_part, rest_part, seen = {}, {}, {}
	for _, nid in ipairs(raw) do
		if (include_main or nid ~= main_node) and not seen[nid] then
			seen[nid] = true
			if fav_first and valid_map[nid] and valid_map[nid].is_fav == "1" then
				fav_part[#fav_part + 1] = nid
			else
				rest_part[#rest_part + 1] = nid
			end
		end
	end
	local result = {}
	for _, nid in ipairs(fav_part) do result[#result + 1] = nid end
	for _, nid in ipairs(rest_part) do result[#result + 1] = nid end
	return result, valid_map
end

function get_failover_pool_nodes(main_node)
	local strategy = uci_get_c("@global[0]", "failover_strategy") or "optimal"
	return get_failover_backup_nodes_list(main_node, strategy == "optimal")
end

function resolve_smart_seed_node(main_node)
	local strategy = uci_get_c("@global[0]", "failover_strategy") or "optimal"
	if strategy ~= "optimal" then
		return main_node or ""
	end
	local pool, valid_map = get_failover_backup_nodes_list(main_node, true)
	if #pool == 0 then
		return main_node or ""
	end
	if #pool == 1 then
		return pool[1]
	end

	local now = os.time() or 0
	local fav_first = (uci_get_c("@global[0]", "failover_fav_first") == "1")
	local rh_mode = is_returnhome_mode()
	local rtt_map = read_smart_rtt_map("socks_failover")
	local score_map = read_smart_score_map("socks_failover")
	local scache = read_stall_cache and read_stall_cache() or {}

	local fresh_http_cnt = 0
	local best_id, best_sc, best_rtt, best_is_fav = nil, -1, 999999, false
	local main_in_pool, main_ok, main_sc, main_rtt, main_fav = false, false, 0, 999999, false

	for _, nid in ipairs(pool) do
		local rec = rtt_map[nid]
		local srec = score_map[nid]
		local st_rec = scache[nid]
		local is_stalled = (st_rec and (st_rec.stalled or st_rec.failed) and (now - (tonumber(st_rec.ts) or 0)) < 1800) and true or false
		local is_f = (fav_first and valid_map and valid_map[nid] and valid_map[nid].is_fav == "1") and true or false
		if nid == main_node then
			main_in_pool = true
			main_fav = is_f
		end
		if rec and rec.stage == "http" and rec.rtt and rec.rtt > 0 and (now - (tonumber(rec.ts) or 0)) <= 7200 and not is_stalled then
			if (now - (tonumber(rec.ts) or 0)) <= 3600 then
				fresh_http_cnt = fresh_http_cnt + 1
			end
			local sc = (srec and srec.score and srec.score > 0) and srec.score or compute_fallback_smart_score(rec.rtt, "http")
			if nid == main_node then
				main_ok = true
				main_sc = sc
				main_rtt = rec.rtt
			end
			if (is_f and not best_is_fav)
				or ((is_f == best_is_fav) and (sc > best_sc or (sc == best_sc and rec.rtt < best_rtt))) then
				best_id = nid
				best_sc = sc
				best_rtt = rec.rtt
				best_is_fav = is_f
			end
		end
	end

	-- When we already have fresh HTTP measurements across candidates, pick optimal node (with minor reload stability guard)
	if fresh_http_cnt >= 2 and best_id then
		if main_in_pool and main_ok and (main_fav == best_is_fav) and main_rtt <= 95 and (best_sc - main_sc) < 4 and (main_rtt - best_rtt) < 20 then
			return main_node
		end
		return best_id
	end

	-- Cold-boot fast parallel non-blocking TCP handshake pre-screen (< 420ms) when HTTP cache is empty/sparse
	local tcp_cands, cand_meta = {}, {}
	for idx, nid in ipairs(pool) do
		local sec = (valid_map and valid_map[nid]) or uci_get_c(nid)
		if sec and sec[".type"] == "nodes" then
			local port_num = tonumber(sec.port)
			local addr = trim(sec.address or "")
			if port_num and port_num >= 1 and port_num <= 65535 and not is_placeholder_node_addr(addr)
				and (not sec.chain_proxy or sec.chain_proxy == "") and not is_udp_only_node(sec) then
				local tier, pen = score_quickstart_affinity(sec.remarks or "", rh_mode)
				local is_f = (fav_first and sec.is_fav == "1") and true or false
				cand_meta[#cand_meta + 1] = {
					id = nid,
					address = addr,
					port = port_num,
					tier = tier,
					penalty = pen or 0,
					is_fav = is_f,
					idx = idx,
				}
			end
		end
	end

	if #cand_meta > 0 then
		table.sort(cand_meta, function(a, b)
			if a.is_fav ~= b.is_fav then return a.is_fav end
			if a.tier ~= b.tier then return a.tier < b.tier end
			return a.idx < b.idx
		end)
		local max_p = math.min(24, #cand_meta)
		local hosts = {}
		for i = 1, max_p do hosts[#hosts + 1] = cand_meta[i].address end
		local ok_h, host_ips = pcall(resolve_hosts_parallel_cached, hosts)
		host_ips = (ok_h and type(host_ips) == "table") and host_ips or {}
		for i = 1, max_p do
			local c = cand_meta[i]
			tcp_cands[#tcp_cands + 1] = {
				id = c.id,
				address = c.address,
				ip = host_ips[c.address],
				port = c.port,
				meta = c,
			}
		end
		local ok_p, tcp_res, ran = pcall(probe_tcp_endpoints_concurrent, tcp_cands, 420)
		if ok_p and ran and type(tcp_res) == "table" then
			local tstr = os.date("%H:%M:%S")
			local best_tcp_id, best_eff, best_tcp_fav, best_tcp_tier = nil, 999999, false, 99
			for _, it in ipairs(tcp_cands) do
				local ms = tonumber(tcp_res[it.id]) or 0
				local prev = rtt_map[it.id]
				if ms > 0 then
					if not (prev and prev.stage == "http" and prev.rtt > 0 and (now - (prev.ts or 0)) < 1800) then
						rtt_map[it.id] = { rtt = ms, stage = "tcp", time = tstr, ts = now }
					end
					local m = it.meta
					local eff = ms + m.penalty
					if (m.is_fav and not best_tcp_fav)
						or ((m.is_fav == best_tcp_fav) and (m.tier < best_tcp_tier or (m.tier == best_tcp_tier and eff < best_eff))) then
						best_tcp_id = it.id
						best_eff = eff
						best_tcp_fav = m.is_fav
						best_tcp_tier = m.tier
					end
				else
					if not (prev and prev.stage == "http" and prev.rtt > 0 and (now - (prev.ts or 0)) < 600) then
						rtt_map[it.id] = { rtt = 0, stage = "fail", time = tstr, ts = now }
					end
				end
			end
			pcall(function()
				local lines = {}
				for k, rec in pairs(rtt_map) do
					lines[#lines + 1] = string.format("%s|%d|%s|%s|%d", k, rec.rtt or 0, rec.stage or "tcp", rec.time or tstr, rec.ts or now)
				end
				if #lines > 0 then
					local payload = table.concat(lines, "\n") .. "\n"
					fs.mkdirr(CACHE_PATH)
					fs.writefile(CACHE_PATH .. "/smart_optimal.rtt", payload)
					if fs.access(TMP_PATH) then
						fs.writefile(TMP_PATH .. "/socks_auto_switch_socks_failover.rtt", payload)
					end
				end
			end)
			if best_id and (not best_tcp_id or (best_is_fav and not best_tcp_fav)) then
				return best_id
			end
			if best_tcp_id then
				return best_tcp_id
			end
		end
	end

	if best_id then return best_id end
	if main_in_pool then return main_node end
	return pool[1]
end

function read_smart_rtt_map(id)
	id = trim(id or "socks_failover")
	local rtt_file = TMP_PATH .. "/socks_auto_switch_" .. id .. ".rtt"
	if not fs.access(rtt_file) and id == "socks_failover" then
		local persist_rtt = CACHE_PATH .. "/smart_optimal.rtt"
		local seed_file = CACHE_PATH .. "/quickstart_seed.rtt"
		if fs.access(persist_rtt) then
			rtt_file = persist_rtt
		elseif fs.access(seed_file) then
			rtt_file = seed_file
		end
	end
	local map = {}
	if fs.access(rtt_file) then
		local content = fs.readfile(rtt_file) or ""
		for line in content:gmatch("[^\r\n]+") do
			local nid, ms, stage, tstr, ts = line:match("^([^|]+)|([^|]*)|([^|]*)|([^|]*)|?(.*)$")
			if nid and nid ~= "" then
				map[nid] = {
					rtt = tonumber(ms) or 0,
					stage = (stage ~= "" and stage) or "http",
					time = tstr or "",
					ts = tonumber(ts) or 0,
				}
			end
		end
	end
	-- Overlay fresh Connectivity Speed Test (delays_cache HTTP URLTest & node_detect TCP/TLS fallback) into Smart Optimal
	if id == "socks_failover" then
		local now = os.time() or 0
		local dcache = read_delays_cache and read_delays_cache() or {}
		for nid, d in pairs(dcache) do
			if type(d) == "table" then
				local dts = tonumber(d.ts) or 0
				if dts > 0 and (now - dts) <= 7200 then
					local cur = map[nid]
					if not cur or dts > (cur.ts or 0) or (cur.stage == "tcp" and dts >= ((cur.ts or 0) - 60)) then
						local tstr = os.date("%H:%M:%S", dts)
						if d.code == "ok" and tonumber(d.ms) and tonumber(d.ms) > 0 then
							map[nid] = { rtt = math.floor(tonumber(d.ms) + 0.5), stage = "http", time = tstr, ts = dts }
						elseif d.code and d.code ~= "ok" and d.code ~= "skip" then
							map[nid] = { rtt = 0, stage = "fail", time = tstr, ts = dts }
						end
					end
				end
			end
		end
		local det = read_detect_cache and read_detect_cache() or {}
		for nid, dt in pairs(det) do
			if not map[nid] and type(dt) == "table" then
				local dts = tonumber(dt.ts) or 0
				if dts > 0 and (now - dts) <= 3600 then
					local pms = tonumber(dt.ping) or -1
					local tstr = os.date("%H:%M:%S", dts)
					if dt.ok and pms > 0 then
						map[nid] = { rtt = math.floor(pms + 0.5), stage = "tcp", time = tstr, ts = dts }
					elseif dt.ok == false then
						map[nid] = { rtt = 0, stage = "fail", time = tstr, ts = dts }
					end
				end
			end
		end
	end
	return map
end

function compute_fallback_smart_score(rtt_ms, stage)
	local ms = tonumber(rtt_ms) or 0
	if stage == "fail" or ms <= 0 then return 0 end
	local eff_ms = (stage == "tcp") and (ms * 1.6 + 28.0) or ms
	local lat_s = 100.0 / (1.0 + 0.32 * math.log(1.0 + (eff_ms / 95.0)))
	if stage == "tcp" then
		lat_s = lat_s - 4.0
	end
	local sc = math.floor(lat_s + 0.5)
	local max_sc = (stage == "tcp") and 84 or 99
	if sc < 1 then sc = 1 elseif sc > max_sc then sc = max_sc end
	return sc
end

local function _calc_composite_smart_score(eff_ms, ok_c, fail_c, deg, biz_c, is_fail)
	if is_fail or eff_ms <= 0 then return 0 end
	local lat_s = 100.0 / (1.0 + 0.32 * math.log(1.0 + (eff_ms / 95.0)))
	local tot = ok_c + fail_c
	local loss_p = (tot >= 2.0) and ((fail_c / tot) * 32.0) or 0.0
	local deg_p = (deg > 0) and 10.0 or 0.0
	local bc = math.min(3.0, tonumber(biz_c) or 0.0)
	local sc = math.floor(lat_s - loss_p - deg_p - (bc * 6.0) + 0.5)
	if sc < 1 then sc = 1 elseif sc > 99 then sc = 99 end
	return sc
end

function read_smart_score_map(id)
	id = trim(id or "socks_failover")
	local score_file = TMP_PATH .. "/socks_auto_switch_" .. id .. ".score"
	if not fs.access(score_file) and id == "socks_failover" and fs.access(CACHE_PATH .. "/smart_optimal.score") then
		score_file = CACHE_PATH .. "/smart_optimal.score"
	end
	local biz_file = TMP_PATH .. "/socks_auto_switch_" .. id .. ".biz"
	local biz_map = {}
	local now = os.time() or 0
	if fs.access(biz_file) then
		for line in (fs.readfile(biz_file) or ""):gmatch("[^\r\n]+") do
			local nid, cnt, ts = line:match("^([^|]+)|([^|]+)|(%d+)")
			if nid and cnt then
				local dt = math.max(0, now - (tonumber(ts) or 0))
				local dec = (tonumber(cnt) or 0) * math.exp(-0.693147 * dt / 900.0)
				if dec >= 0.15 then
					biz_map[nid] = dec
				end
			end
		end
	end
	local map = {}
	if fs.access(score_file) then
		for line in (fs.readfile(score_file) or ""):gmatch("[^\r\n]+") do
			local nid, last_m, ema, ok_c, fail_c, deg, sc, bc, ts = line:match("^([^|]+)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|?(.*)$")
			if nid and nid ~= "" then
				local rec_ts = tonumber(ts) or 0
				if rec_ts == 0 or (now - rec_ts) <= 7200 then
					local ok_n = tonumber(ok_c) or 0
					local fail_n = tonumber(fail_c) or 0
					local tot = ok_n + fail_n
					local loss_pct = (tot >= 1.5) and math.floor((fail_n / tot) * 100 + 0.5) or 0
					local live_biz = biz_map[nid] or tonumber(bc) or 0
					map[nid] = {
						rtt = tonumber(last_m) or 0,
						ema_rtt = tonumber(ema) or 0,
						loss_pct = loss_pct,
						degraded = (tonumber(deg) or 0) > 0,
						score = tonumber(sc) or 0,
						biz_fails = math.floor(live_biz + 0.49),
						ts = rec_ts,
					}
				end
			end
		end
	end
	if id == "socks_failover" then
		local dcache = read_delays_cache and read_delays_cache() or {}
		for nid, d in pairs(dcache) do
			if type(d) == "table" then
				local dts = tonumber(d.ts) or 0
				local cur = map[nid]
				if dts > 0 and (now - dts) <= 7200 and (not cur or dts > (cur.ts or 0)) then
					local live_biz = biz_map[nid] or 0
					if d.code == "ok" and tonumber(d.ms) and tonumber(d.ms) > 0 then
						local ms = math.floor(tonumber(d.ms) + 0.5)
						local ema = (cur and cur.ema_rtt and cur.ema_rtt > 0) and math.floor(cur.ema_rtt * 0.75 + math.min(ms, cur.ema_rtt * 2.5 + 50) * 0.25 + 0.5) or ms
						local deg = (ms > ema * 1.55 and ms > ema + 80) and 1 or 0
						map[nid] = {
							rtt = ms,
							ema_rtt = ema,
							loss_pct = cur and cur.loss_pct or 0,
							degraded = deg > 0,
							score = _calc_composite_smart_score(ms, 1.0, 0.0, deg, live_biz, false),
							biz_fails = math.floor(live_biz + 0.49),
							ts = dts,
						}
					elseif d.code and d.code ~= "ok" and d.code ~= "skip" then
						map[nid] = {
							rtt = 0,
							ema_rtt = cur and cur.ema_rtt or 0,
							loss_pct = (cur and cur.loss_pct and cur.loss_pct > 0) and cur.loss_pct or 100,
							degraded = true,
							score = 0,
							biz_fails = math.floor(live_biz + 0.49),
							ts = dts,
						}
					end
				end
			end
		end
		local scache = read_stall_cache and read_stall_cache() or {}
		for nid, st in pairs(scache) do
			if type(st) == "table" and (now - (tonumber(st.ts) or 0)) <= 1800 then
				local cur = map[nid]
				if cur then
					if st.failed and (tonumber(st.ts) or 0) >= (cur.ts or 0) then
						cur.degraded = true
						cur.score = 0
					elseif st.stalled and not cur.degraded then
						cur.degraded = true
						if cur.score and cur.score > 0 then
							cur.score = math.max(1, cur.score - 10)
						end
					end
				end
			end
		end
	end
	for nid, bval in pairs(biz_map) do
		if not map[nid] then
			map[nid] = {
				rtt = 0, ema_rtt = 0, loss_pct = 0,
				degraded = false, score = 0,
				biz_fails = math.floor(bval + 0.49), ts = now,
			}
		end
	end
	return map
end

-- Synchronize Connectivity Speed Test (HTTP URLTest & 32KB Anti-Stall) results directly into Smart Optimal .rtt & .score files
function sync_delays_to_smart_optimal(updates_map)
	if type(updates_map) ~= "table" or not next(updates_map) then return end
	local now = os.time() or 0
	local pid_s = tostring(nixio.getpid() or "0")
	local live_rtt_f = TMP_PATH .. "/socks_auto_switch_socks_failover.rtt"
	local cache_rtt_f = CACHE_PATH .. "/smart_optimal.rtt"
	local live_sc_f = TMP_PATH .. "/socks_auto_switch_socks_failover.score"
	local cache_sc_f = CACHE_PATH .. "/smart_optimal.score"
	local biz_file = TMP_PATH .. "/socks_auto_switch_socks_failover.biz"

	local biz_map = {}
	if fs.access(biz_file) then
		for line in (fs.readfile(biz_file) or ""):gmatch("[^\r\n]+") do
			local nid, cnt, ts = line:match("^([^|]+)|([^|]+)|(%d+)")
			if nid and cnt then
				local dt = math.max(0, now - (tonumber(ts) or 0))
				local dec = (tonumber(cnt) or 0) * math.exp(-0.693147 * dt / 900.0)
				if dec >= 0.15 then biz_map[nid] = dec end
			end
		end
	end

	local rtt_src = fs.access(live_rtt_f) and live_rtt_f or (fs.access(cache_rtt_f) and cache_rtt_f or (CACHE_PATH .. "/quickstart_seed.rtt"))
	local raw_rtts = {}
	if fs.access(rtt_src) then
		for line in (fs.readfile(rtt_src) or ""):gmatch("[^\r\n]+") do
			local nid, ms, stg, tstr, ts = line:match("^([^|]+)|([^|]*)|([^|]*)|([^|]*)|?(.*)$")
			if nid and nid ~= "" then
				local rts = tonumber(ts) or 0
				if rts == 0 or (now - rts) <= 7200 then
					raw_rtts[nid] = { ms = tonumber(ms) or 0, stage = (stg ~= "" and stg) or "http", tstr = tstr or "", ts = rts }
				end
			end
		end
	end

	local sc_src = fs.access(live_sc_f) and live_sc_f or cache_sc_f
	local raw_scores = {}
	if fs.access(sc_src) then
		for line in (fs.readfile(sc_src) or ""):gmatch("[^\r\n]+") do
			local nid, lm, ema, ok_c, fail_c, deg, sc, bc, ts = line:match("^([^|]+)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|?(.*)$")
			if nid and nid ~= "" then
				local sts = tonumber(ts) or 0
				if sts == 0 or (now - sts) <= 7200 then
					raw_scores[nid] = {
						last_m = tonumber(lm) or 0,
						ema = tonumber(ema) or 0,
						ok_c = tonumber(ok_c) or 0,
						fail_c = tonumber(fail_c) or 0,
						deg = tonumber(deg) or 0,
						sc = tonumber(sc) or 0,
						bc = tonumber(bc) or 0,
						ts = sts,
					}
				end
			end
		end
	end

	local scache = read_stall_cache and read_stall_cache() or {}
	for nid, u in pairs(updates_map) do
		if nid ~= "" and type(u) == "table" then
			local uts = tonumber(u.ts) or now
			local tstr = os.date("%H:%M:%S", uts)
			local is_fail = (not u.ok) or (tonumber(u.ms) or 0) <= 0
			local ms_n = is_fail and 0 or math.max(1, math.floor(tonumber(u.ms) + 0.5))
			local st_rec = scache[nid]
			local is_stalled = u.stalled or (st_rec and st_rec.stalled and (now - (tonumber(st_rec.ts) or 0)) <= 1800)

			raw_rtts[nid] = {
				ms = ms_n,
				stage = is_fail and "fail" or (u.stage or "http"),
				tstr = tstr,
				ts = uts,
			}

			local prev = raw_scores[nid]
			local ema = prev and prev.ema or 0
			local ok_c = (prev and prev.ok_c or 0) * 0.85
			local fail_c = (prev and prev.fail_c or 0) * 0.85
			local deg = prev and prev.deg or 0
			if is_fail then
				fail_c = fail_c + 1.0
				deg = 1
			else
				ok_c = ok_c + 1.0
				if ema <= 0 then
					ema = ms_n
				else
					local cap = ema * 2.5 + 50
					local eff = (ms_n > cap) and cap or ms_n
					ema = math.floor(ema * 0.75 + eff * 0.25 + 0.5)
				end
				if is_stalled or (ms_n > ema * 1.55 and ms_n > ema + 80) then
					deg = 1
				elseif ms_n <= ema * 1.25 + 20 then
					deg = 0
				end
			end
			local bc = biz_map[nid] or 0.0
			local sc = _calc_composite_smart_score(ms_n, ok_c, fail_c, deg, bc, is_fail)
			raw_scores[nid] = {
				last_m = ms_n,
				ema = ema,
				ok_c = ok_c,
				fail_c = fail_c,
				deg = deg,
				sc = sc,
				bc = bc,
				ts = uts,
			}
		end
	end

	local rtt_lines = {}
	for nid, r in pairs(raw_rtts) do
		rtt_lines[#rtt_lines + 1] = string.format("%s|%d|%s|%s|%d", nid, r.ms, r.stage, r.tstr, r.ts)
	end
	local sc_lines = {}
	for nid, s in pairs(raw_scores) do
		sc_lines[#sc_lines + 1] = string.format("%s|%d|%d|%.2f|%.2f|%d|%d|%.2f|%d",
			nid, s.last_m, s.ema, s.ok_c, s.fail_c, s.deg, s.sc, s.bc, s.ts)
	end

	local rtt_payload = (#rtt_lines > 0) and (table.concat(rtt_lines, "\n") .. "\n") or ""
	local sc_payload = (#sc_lines > 0) and (table.concat(sc_lines, "\n") .. "\n") or ""
	local function atomic_write(dst, content)
		local tf = dst .. ".tmp." .. pid_s
		if fs.writefile(tf, content) then
			os.rename(tf, dst)
		else
			pcall(remove, tf)
		end
	end
	fs.mkdirr(CACHE_PATH)
	atomic_write(cache_rtt_f, rtt_payload)
	atomic_write(cache_sc_f, sc_payload)
	if fs.access(TMP_PATH) then
		atomic_write(live_rtt_f, rtt_payload)
		atomic_write(live_sc_f, sc_payload)
	end
end

-- Reverse sync: mirror HTTP 204 measurements taken by Smart Optimal daemon back into delays_cache.json for Node List UI
function sync_all_smart_http_to_delays_cache(id)
	id = trim(id or "socks_failover")
	local rtt_file = TMP_PATH .. "/socks_auto_switch_" .. id .. ".rtt"
	if not fs.access(rtt_file) then return end
	local now = os.time() or 0
	local tbl = read_delays_cache()
	local changed = false
	for line in (fs.readfile(rtt_file) or ""):gmatch("[^\r\n]+") do
		local nid, ms, stg, _, ts = line:match("^([^|]+)|([^|]*)|([^|]*)|([^|]*)|?(.*)$")
		local rts = tonumber(ts) or 0
		local rms = tonumber(ms) or 0
		if nid and nid ~= "" and rts > 0 and (now - rts) <= 3600 then
			local cur = tbl[nid]
			local cur_ts = (type(cur) == "table" and tonumber(cur.ts)) or 0
			if rts > cur_ts then
				if stg == "http" and rms > 0 then
					tbl[nid] = { ms = rms, code = "ok", unified = true, ts = rts }
					changed = true
				elseif stg == "fail" then
					tbl[nid] = { code = "timeout", label = i18n.translate("Timeout"), ts = rts }
					changed = true
				end
			end
		end
	end
	if changed then
		fs.mkdirr(CACHE_PATH)
		local tf = get_delays_cache_file() .. ".tmp." .. tostring(nixio.getpid() or "0")
		local enc = jsonc.stringify(tbl)
		if enc and fs.writefile(tf, enc) then
			os.rename(tf, get_delays_cache_file())
		else
			pcall(remove, tf)
		end
	end
end

function read_monotonic_ms()
	local up = fs.readfile("/proc/uptime")
	if up then
		local sec = tonumber(up:match("^([%d%.]+)"))
		if sec then return math.floor(sec * 1000 + 0.5) end
	end
	return (os.time() or 0) * 1000
end


AI_RESTRICTED_CODES = {
	HK = true,
	MO = true,
	CN = true,
	RU = true,
	BY = true,
	IR = true,
	KP = true,
}

local REMARK_REGION_PATTERNS = {
	{ code = "HK", kw = { "香港", "hong kong", "hongkong", "hkg" }, abbr = "hk" },
	{ code = "MO", kw = { "澳门", "澳門", "macau", "macao" }, abbr = "mo" },
	{ code = "CN", kw = { "中国", "大陆", "回国", "china", "shenzhen", "shanghai", "beijing", "guangzhou" }, abbr = "cn" },
	{ code = "TW", kw = { "台湾", "台灣", "台北", "taiwan", "taipei", "hinet" }, abbr = "tw" },
	{ code = "JP", kw = { "日本", "东京", "大阪", "japan", "tokyo", "osaka", "nrt", "kix" }, abbr = "jp" },
	{ code = "SG", kw = { "新加坡", "狮城", "singapore", "sin" }, abbr = "sg" },
	{ code = "US", kw = { "美国", "美國", "洛杉矶", "圣何塞", "西雅图", "硅谷", "united states", "america", "los angeles", "san jose", "seattle", "lax", "sjc" }, abbr = "us" },
	{ code = "KR", kw = { "韩国", "韓國", "首尔", "korea", "seoul", "icn" }, abbr = "kr" },
	{ code = "GB", kw = { "英国", "伦敦", "united kingdom", "britain", "london", "lhr" }, abbr = "uk" },
	{ code = "DE", kw = { "德国", "法兰克福", "germany", "frankfurt", "fra" }, abbr = "de" },
	{ code = "NL", kw = { "荷兰", "阿姆斯特丹", "netherlands", "amsterdam", "ams" }, abbr = "nl" },
	{ code = "FR", kw = { "法国", "巴黎", "france", "paris", "cdg" }, abbr = "fr" },
	{ code = "CA", kw = { "加拿大", "多伦多", "温哥华", "canada", "toronto", "vancouver" }, abbr = "ca" },
	{ code = "AU", kw = { "澳大利亚", "澳洲", "悉尼", "australia", "sydney" }, abbr = "au" },
	{ code = "RU", kw = { "俄罗斯", "莫斯科", "russia", "moscow" }, abbr = "ru" },
}

function infer_remark_country_code(remarks)
	if type(remarks) ~= "string" or remarks == "" then return nil end
	local s = remarks:lower()
	for _, entry in ipairs(REMARK_REGION_PATTERNS) do
		for _, kw in ipairs(entry.kw) do
			if s:find(kw, 1, true) then
				return entry.code
			end
		end
	end
	local padded = " " .. s .. " "
	for _, entry in ipairs(REMARK_REGION_PATTERNS) do
		local ab = entry.abbr
		if ab and padded:find("[^%a]" .. ab .. "[^%a]") then
			return entry.code
		end
	end
	if padded:find("[^%a]gb[^%a]") then
		return "GB"
	end
	return nil
end

function read_node_loc_cache()
	local cache_file = CACHE_PATH .. "/node_loc.cache"
	if not fs.access(cache_file) then
		cache_file = TMP_PATH .. "/node_loc.cache"
	end
	local map = {}
	if not fs.access(cache_file) then return map end
	local now = os.time() or 0
	for line in (fs.readfile(cache_file) or ""):gmatch("[^\r\n]+") do
		local nid, cc, ts = line:match("^([^|]+)|([A-Za-z][A-Za-z])|(%d+)$")
		if nid and cc and ((tonumber(ts) or 0) + 86400) > now then
			map[nid] = cc:upper()
		end
	end
	return map
end


-- [[ r67: Single-Process Keep-Alive Batched Clash API Connection Drain, .srs Magic Guard,
--    Subscription Protocol/Prefix Governance & Zero-Flash-Wear Cron Execution Ledger ]] --

local PROTO_CANONICAL_ALIAS = {
	["shadowsocks"] = "ss",
	["ss"] = "ss",
	["shadowsocksr"] = "ssr",
	["ssr"] = "ssr",
	["hy2"] = "hysteria2",
	["hysteria2"] = "hysteria2",
	["tuic"] = "tuic",
	["vless"] = "vless",
	["vmess"] = "vmess",
	["trojan"] = "trojan",
	["anytls"] = "anytls",
	["naive"] = "naive",
	["naiveproxy"] = "naive",
	["wg"] = "wireguard",
	["warp"] = "wireguard",
	["wireguard"] = "wireguard",
	["_wireguard"] = "wireguard",
	["socks5"] = "socks",
	["socks"] = "socks",
	["http"] = "http",
	["https"] = "http",
	["ssh"] = "ssh",
	["masque"] = "masque",
	["masque-client"] = "masque",
	["tor"] = "tor",
}

function normalize_node_proto_key(node_or_proto)
	local raw_p = ""
	if type(node_or_proto) == "table" then
		local t = trim(tostring(node_or_proto.type or "")):lower()
		local p = trim(tostring(node_or_proto.protocol or "")):lower()
		if t == "hysteria2" then
			raw_p = "hysteria2"
		elseif t == "naiveproxy" then
			raw_p = "naive"
		elseif t == "ssr" then
			raw_p = "ssr"
		elseif t == "ss" or t == "shadowsocks" or t == "shadowsocks-rust" then
			raw_p = "ss"
		elseif p ~= "" then
			raw_p = p
		else
			raw_p = t
		end
	else
		raw_p = trim(tostring(node_or_proto or "")):lower()
	end
	raw_p = raw_p:gsub("^_", "")
	return PROTO_CANONICAL_ALIAS[raw_p] or raw_p
end

function parse_sub_protocol_set(proto_list)
	local set_map = {}
	local cnt = 0
	local function add_tok(raw_tok)
		for sub in tostring(raw_tok or ""):gmatch("[^,%s;|/]+") do
			local k = normalize_node_proto_key(sub)
			if k ~= "" and not set_map[k] then
				set_map[k] = true
				cnt = cnt + 1
			end
		end
	end
	if type(proto_list) == "table" then
		for _, item in ipairs(proto_list) do
			add_tok(item)
		end
	elseif type(proto_list) == "string" then
		add_tok(proto_list)
	end
	return set_map, cnt
end

function passes_sub_protocol_filter(node_or_proto, mode, proto_list)
	local m = trim(tostring(mode or "0")):lower()
	if m == "" or m == "0" or m == "all" then
		return true
	end
	local pset, cnt = parse_sub_protocol_set(proto_list)
	if cnt == 0 then
		return true
	end
	local pkey = normalize_node_proto_key(node_or_proto)
	if pkey == "" then
		return true
	end
	if m == "keep" or m == "whitelist" or m == "1" then
		return pset[pkey] == true
	elseif m == "discard" or m == "blacklist" or m == "2" then
		return pset[pkey] ~= true
	end
	return true
end

function sanitize_sub_remark_prefix(raw_pfx)
	if type(raw_pfx) ~= "string" then return "" end
	local clean = raw_pfx:gsub("[\r\n\t]+", " "):gsub("^%s+", "")
	if clean == "" then return "" end
	local had_trail_space = (clean:sub(-1) == " ")
	clean = trim(clean)
	if clean == "" then return "" end
	if #clean > 32 then
		clean = clean:sub(1, 32)
	end
	return had_trail_space and (clean .. " ") or clean
end

function apply_sub_remark_prefix(raw_remark, raw_pfx)
	local rmk = tostring(raw_remark or "")
	local pfx = sanitize_sub_remark_prefix(raw_pfx)
	if pfx == "" or rmk == "" then
		return rmk
	end
	if rmk:sub(1, #pfx) == pfx then
		return rmk
	end
	local pfx_trim = trim(pfx)
	if pfx_trim ~= "" and rmk:sub(1, #pfx_trim) == pfx_trim then
		local next_ch = rmk:sub(#pfx_trim + 1, #pfx_trim + 1)
		if next_ch == "" or next_ch == " " then
			return rmk
		end
	end
	return pfx .. rmk
end

local _sub_prefix_cache = nil
function invalidate_sub_prefix_cache()
	_sub_prefix_cache = nil
end

local function load_sub_prefix_cache()
	if _sub_prefix_cache then return _sub_prefix_cache end
	local by_grp = {}
	local list = {}
	pcall(function()
		uci:foreach(appname, "subscribe_list", function(s)
			local pfx = sanitize_sub_remark_prefix(s.remark_prefix)
			if pfx ~= "" then
				local g = trim(tostring(s.remark or "")):lower()
				if g ~= "" then
					by_grp[g] = pfx
				end
				list[#list + 1] = pfx
			end
		end)
	end)
	table.sort(list, function(a, b) return #a > #b end)
	_sub_prefix_cache = { by_grp = by_grp, list = list }
	return _sub_prefix_cache
end

function strip_sub_remark_prefix_for_region(nid, remarks)
	local rmk = tostring(remarks or "")
	if rmk == "" then return "" end
	local cache = load_sub_prefix_cache()
	if not cache or (#cache.list == 0) then
		return rmk
	end
	local function try_strip(pfx)
		if not pfx or pfx == "" then return nil end
		if rmk:sub(1, #pfx) == pfx then
			local rest = trim(rmk:sub(#pfx + 1))
			if rest ~= "" then return rest end
		end
		local pfx_t = trim(pfx)
		if pfx_t ~= "" and rmk:sub(1, #pfx_t) == pfx_t then
			local rest = trim(rmk:sub(#pfx_t + 1))
			if rest ~= "" then return rest end
		end
		return nil
	end
	if nid and nid ~= "" then
		local grp = trim(tostring(uci_get_c(nid, "group") or "")):lower()
		if grp ~= "" and cache.by_grp[grp] then
			local stripped = try_strip(cache.by_grp[grp])
			if stripped then return stripped end
		end
	end
	for _, pfx in ipairs(cache.list) do
		local stripped = try_strip(pfx)
		if stripped then return stripped end
	end
	return rmk
end

function validate_srs_or_json_ruleset(fpath, expected_fmt)
	if type(fpath) ~= "string" or fpath == "" or not fs.access(fpath) then
		return false, "missing"
	end
	local sz = tonumber(fs.stat(fpath, "size") or 0) or 0
	if sz < 8 then
		return false, "too_small"
	end
	local f = io.open(fpath, "rb")
	if not f then return false, "open_failed" end
	local head = f:read(512) or ""
	f:close()
	local head_low = head:lower()
	if head_low:find("<!doctype html", 1, true) or head_low:find("<html", 1, true) or head_low:find("<head>", 1, true) then
		return false, "html_error_page"
	end
	local is_srs = (expected_fmt == "binary") or (fpath:sub(-4):lower() == ".srs")
	if is_srs then
		if head:sub(1, 3) ~= "SRS" then
			return false, "invalid_srs_magic"
		end
		local ver = head:byte(4) or 0
		if ver < 1 or ver > 32 then
			return false, "invalid_srs_version"
		end
		return true, "srs_v" .. tostring(ver)
	end
	local raw = fs.readfile(fpath) or ""
	local ok, tbl = pcall(jsonc.parse, raw)
	if not ok or type(tbl) ~= "table" or type(tbl.rules) ~= "table" then
		return false, "invalid_json_rules"
	end
	return true, "json_rules_" .. tostring(#tbl.rules)
end

function clash_api_batch_delete_connections(conn_ids)
	if type(conn_ids) ~= "table" or #conn_ids == 0 then
		return 0
	end
	local clean_ids = {}
	local seen = {}
	for _, raw_id in ipairs(conn_ids) do
		local cid = trim(tostring(raw_id or ""))
		if cid ~= "" and cid ~= "all" and cid:match("^[%w%-_]+$") and not seen[cid] then
			seen[cid] = true
			clean_ids[#clean_ids + 1] = cid
			if #clean_ids >= 500 then break end
		end
	end
	if #clean_ids == 0 then
		return 0
	end
	if type(_G._KWALL_TEST_CLASH_BATCH_DEL) == "function" then
		return _G._KWALL_TEST_CLASH_BATCH_DEL(clean_ids)
	end
	local api_port = get_cache_var("CLASH_API_PORT")
	if not api_port or api_port == "" or not tostring(api_port):match("^%d+$") then
		return 0
	end
	local secret_file = TMP_PATH .. "/clash_api.secret"
	local secret = fs.access(secret_file) and trim(fs.readfile(secret_file) or "") or ""
	local hdr = (secret ~= "") and ("-H " .. util.shellquote("Authorization: Bearer " .. secret) .. " ") or ""
	local base_url = "http://127.0.0.1:" .. tostring(api_port) .. "/connections/"
	local chunk_sz = 80
	for i = 1, #clean_ids, chunk_sz do
		local urls = {}
		for j = i, math.min(#clean_ids, i + chunk_sz - 1) do
			urls[#urls + 1] = util.shellquote(base_url .. clean_ids[j])
		end
		local cmd = "/usr/bin/curl -fsS --connect-timeout 1 --max-time 3 -X DELETE "
			.. hdr .. table.concat(urls, " ") .. " >/dev/null 2>&1"
		sys.call(cmd)
	end
	return #clean_ids
end



local CRON_LEDGER_MAX = 40
local function cron_ledger_path()
	return CACHE_PATH .. "/cron_ledger.json"
end

function read_cron_ledger()
	local p = cron_ledger_path()
	if not fs.access(p) then
		p = TMP_PATH .. "/cron_ledger.json"
		if not fs.access(p) then return {} end
	end
	local raw = fs.readfile(p) or ""
	if raw == "" then return {} end
	local ok, tbl = pcall(jsonc.parse, raw)
	if ok and type(tbl) == "table" then
		return tbl
	end
	return {}
end

function append_cron_ledger(entry)
	if type(entry) ~= "table" then return false end
	pcall(fs.mkdirr, CACHE_PATH)
	local list = read_cron_ledger()
	local rec = {
		ts = tonumber(entry.ts) or (os.time() or 0),
		task = tostring(entry.task or "sub"),
		trigger = tostring(entry.trigger or "cron"),
		target = trim(tostring(entry.target or "")),
		duration_ms = math.max(0, math.floor(tonumber(entry.duration_ms) or 0)),
		status = tostring(entry.status or "ok"),
		summary = trim(tostring(entry.summary or "")),
	}
	local next_list = { rec }
	for i = 1, math.min(#list, CRON_LEDGER_MAX - 1) do
		if type(list[i]) == "table" then
			next_list[#next_list + 1] = list[i]
		end
	end
	local serialized = jsonc.stringify(next_list) or "[]"
	local pid = (nixio and nixio.getpid and nixio.getpid()) or math.random(10000, 99999)
	local tmp_p = cron_ledger_path() .. ".tmp." .. tostring(pid)
	fs.writefile(tmp_p, serialized)
	os.rename(tmp_p, cron_ledger_path())
	return true
end

function clear_cron_ledger()
	pcall(fs.remove, cron_ledger_path())
	pcall(fs.remove, TMP_PATH .. "/cron_ledger.json")
	return true
end

function get_node_effective_region(nid, remarks, loc_map)
	loc_map = loc_map or read_node_loc_cache()
	local verified_cc = nid and loc_map[nid] or nil
	local clean_rmk = strip_sub_remark_prefix_for_region(nid, remarks)
	local inferred_cc = infer_remark_country_code(clean_rmk)
	if verified_cc and verified_cc ~= "" then
		return verified_cc, true, (inferred_cc ~= nil and inferred_cc ~= verified_cc), inferred_cc
	end
	return inferred_cc, false, false, inferred_cc
end

function is_ai_clean_node(nid, sec, loc_map)
	if not sec then return false end
	local rmk = sec.remarks or sec.remark or ""
	if is_failover_info_node(rmk) or (not is_auto_endpoint_node(sec) and is_placeholder_node_addr(sec.address)) then
		return false
	end
	local cc, is_verified = get_node_effective_region(nid, rmk, loc_map)
	if cc and AI_RESTRICTED_CODES[cc] then
		return false
	end
	if not is_verified then
		local clean_rmk = strip_sub_remark_prefix_for_region(nid, rmk)
		local s = clean_rmk:lower()
		if s:find("香港", 1, true) or s:find("澳门", 1, true) or s:find("回国", 1, true) or s:find("俄罗斯", 1, true) then
			return false
		end
	end
	return true
end

local AI_REGION_PREF_SCORE = {
	US = 1,
	JP = 2,
	SG = 3,
	TW = 4,
	KR = 5,
	GB = 6,
	DE = 7,
	NL = 8,
	CA = 9,
	AU = 10,
	FR = 11,
}

DYNAMIC_SHUNT_TARGETS = {
	{ key = "_auto_hk", cc = "HK", label = "Auto Optimal: Hong Kong Pool" },
	{ key = "_auto_tw", cc = "TW", label = "Auto Optimal: Taiwan Pool" },
	{ key = "_auto_sg", cc = "SG", label = "Auto Optimal: Singapore Pool" },
	{ key = "_auto_jp", cc = "JP", label = "Auto Optimal: Japan Pool" },
	{ key = "_auto_us", cc = "US", label = "Auto Optimal: United States Pool" },
	{ key = "_auto_kr", cc = "KR", label = "Auto Optimal: South Korea Pool" },
	{ key = "_auto_keyword", cc = nil, label = "Auto Optimal: Match by Keywords" },
}

local DYNAMIC_TARGET_CC_MAP = {
	_auto_hk = "HK",
	_auto_tw = "TW",
	_auto_sg = "SG",
	_auto_jp = "JP",
	_auto_us = "US",
	_auto_kr = "KR",
}

function is_dynamic_shunt_target(val)
	if not val or val == "" then return false end
	return val == "_ai_sticky" or val == "_auto_keyword" or DYNAMIC_TARGET_CC_MAP[val] ~= nil
end

local function match_keyword_expr(remarks, expr)
	expr = trim(tostring(expr or ""))
	if expr == "" then return false end
	local rlow = tostring(remarks or ""):lower()
	for token in expr:gmatch("[^|,\r\n]+") do
		local t = trim(token):lower()
		if t ~= "" then
			if rlow:find(t, 1, true) then
				return true
			end
			local ok, matched = pcall(function() return rlow:find(t) ~= nil end)
			if ok and matched then
				return true
			end
		end
	end
	return false
end

function get_dynamic_shunt_candidates(target, keyword_expr, max_count, prefer_core)
	if target == "_ai_sticky" then
		return get_ai_sticky_candidates(max_count or 8, prefer_core)
	end
	max_count = tonumber(max_count) or 12
	prefer_core = (prefer_core or ""):lower()
	local want_cc = DYNAMIC_TARGET_CC_MAP[target]
	if not want_cc and target ~= "_auto_keyword" then
		return {}
	end
	if target == "_auto_keyword" and trim(tostring(keyword_expr or "")) == "" then
		return {}
	end

	local exclude_mult = (uci_get_c("@global[0]", "failover_exclude_mult") or "1") == "1"
	local loc_map = read_node_loc_cache()
	local rtt_map = read_smart_rtt_map("socks_failover")
	local avail_cache = {}
	local primary_cands, mult_cands = {}, {}

	for idx, e in ipairs(get_valid_nodes()) do
		if e.node_type == "normal" then
			local t = e.type or ""
			if avail_cache[t] == nil then
				avail_cache[t] = is_node_type_available(t)
			end
			local rmk = e.remarks or e.remark or ""
			if avail_cache[t] and not is_failover_info_node(rmk) and (is_auto_endpoint_node(e) or not is_placeholder_node_addr(e.address)) then
				local matched = false
				if want_cc then
					local cc = get_node_effective_region(e.id, rmk, loc_map)
					matched = (cc == want_cc)
				elseif target == "_auto_keyword" then
					matched = match_keyword_expr(rmk, keyword_expr)
				end
				if matched then
					local rec = rtt_map[e.id]
					local rtt = (rec and rec.stage ~= "fail" and rec.rtt and rec.rtt > 0) and rec.rtt or nil
					local entry = {
						id = e.id,
						idx = idx,
						fail_flag = (rec and rec.stage == "fail") and 1 or 0,
						same_core = (prefer_core ~= "" and t:lower() == prefer_core) and 0 or 1,
						has_rtt = rtt and 0 or 1,
						rtt = rtt or 99999,
					}
					if exclude_mult and is_high_multiplier_node(rmk) then
						mult_cands[#mult_cands + 1] = entry
					else
						primary_cands[#primary_cands + 1] = entry
					end
				end
			end
		end
	end

	local pool = (#primary_cands > 0) and primary_cands or mult_cands
	table.sort(pool, function(a, b)
		if a.fail_flag ~= b.fail_flag then return a.fail_flag < b.fail_flag end
		if a.same_core ~= b.same_core then return a.same_core < b.same_core end
		if a.has_rtt ~= b.has_rtt then return a.has_rtt < b.has_rtt end
		if a.rtt ~= b.rtt then return a.rtt < b.rtt end
		return a.idx < b.idx
	end)

	local out = {}
	for i = 1, math.min(max_count, #pool) do
		out[#out + 1] = pool[i].id
	end
	return out
end

function get_ai_sticky_candidates(max_count, prefer_core)
	max_count = tonumber(max_count) or 8
	prefer_core = (prefer_core or ""):lower()
	local exclude_mult = (uci_get_c("@global[0]", "failover_exclude_mult") or "1") == "1"
	local loc_map = read_node_loc_cache()
	local rtt_map = read_smart_rtt_map("socks_failover")
	local avail_cache = {}
	local primary_cands = {}
	local mult_cands = {}

	local g_def = get_cache_var("socks_failover") or get_cache_var("FAILOVER_MAIN_NODE") or uci_get_c("simpleshunt", "default_node") or uci_get_c("@global[0]", "node") or ""

	for idx, e in ipairs(get_valid_nodes()) do
		if e.node_type == "normal" then
			local t = e.type or ""
			if avail_cache[t] == nil then
				avail_cache[t] = is_node_type_available(t)
			end
			if avail_cache[t] and is_ai_clean_node(e.id, e, loc_map) then
				local rmk = e.remarks or e.remark or ""
				local cc = get_node_effective_region(e.id, rmk, loc_map)
				local rec = rtt_map[e.id]
				local rtt = (rec and rec.stage ~= "fail" and rec.rtt and rec.rtt > 0) and rec.rtt or nil
				local fail_flag = (rec and rec.stage == "fail") and 1 or 0
				local same_core = (prefer_core ~= "" and t:lower() == prefer_core) and 0 or 1
				local is_cur_def = (e.id == g_def) and 0 or 1
				local reg_rank = (cc and AI_REGION_PREF_SCORE[cc]) or 20
				local entry = {
					id = e.id,
					idx = idx,
					fail_flag = fail_flag,
					is_cur_def = is_cur_def,
					same_core = same_core,
					rtt = rtt or 99999,
					has_rtt = rtt and 0 or 1,
					reg_rank = reg_rank,
				}
				if exclude_mult and is_high_multiplier_node(rmk) then
					mult_cands[#mult_cands + 1] = entry
				else
					primary_cands[#primary_cands + 1] = entry
				end
			end
		end
	end

	local chosen = (#primary_cands > 0) and primary_cands or mult_cands
	table.sort(chosen, function(a, b)
		if a.fail_flag ~= b.fail_flag then return a.fail_flag < b.fail_flag end
		if a.is_cur_def ~= b.is_cur_def then return a.is_cur_def < b.is_cur_def end
		if a.same_core ~= b.same_core then return a.same_core < b.same_core end
		if a.has_rtt ~= b.has_rtt then return a.has_rtt < b.has_rtt end
		if a.has_rtt == 0 and math.abs(a.rtt - b.rtt) > 80 then
			return a.rtt < b.rtt
		end
		if a.reg_rank ~= b.reg_rank then return a.reg_rank < b.reg_rank end
		return a.idx < b.idx
	end)

	local out = {}
	for i = 1, math.min(max_count, #chosen) do
		out[#out + 1] = chosen[i].id
	end
	return out
end

function is_quic_udp_node_id(nid)
	if not nid or nid == "" then return false end
	local sec = uci_get_c(nid)
	return is_udp_only_node(sec)
end

function is_singbox_native_node(sec)
	if not sec or sec[".type"] ~= "nodes" then return false end
	if sec.protocol and sec.protocol:find("^_") then return false end
	if sec.chain_proxy == "1" or sec.chain_proxy == "2" then return false end
	local t = (sec.type or ""):lower()
	if t == "sing-box" or t == "socks" then
		return true
	end
	return false
end

function is_singbox_hot_preloadable(sec)
	if not is_singbox_native_node(sec) then return false end
	if is_placeholder_node_addr(sec.address) then return false end
	local proto = (sec.protocol or ""):lower()
	if proto == "wireguard" or proto == "warp" or proto == "masque" or proto == "tailscale" then
		return false
	end
	if (sec.type or ""):lower() == "sing-box" then
		local tr = (sec.transport or ""):lower()
		local sb_ext = is_singbox_extended()
		if tr == "quic" or tr == "mkcp" or tr == "kcp" then
			return false
		end
		if tr == "xhttp" and not sb_ext then
			return false
		end
		local tags = get_singbox_tags() or ""
		if (proto == "hysteria2" or proto == "tuic") and not tags:find("with_quic", 1, true) then
			return false
		end
		if sec.reality == "1" and not tags:find("with_utls", 1, true) then
			return false
		end
		if proto == "naive" and not tags:find("with_naive_outbound", 1, true) then
			return false
		end
		if proto == "ssh" and not singbox_has_ssh(tags) then
			return false
		end
	end
	return true
end

function singbox_has_sdns(tags)
	if not is_singbox_extended() then
		return false
	end
	tags = tags or get_singbox_tags() or ""
	if tags:find("kwall_slim", 1, true) then
		return tags:find("with_sdns", 1, true) ~= nil
	end
	return true
end

function singbox_has_ssh(tags)
	tags = tags or get_singbox_tags() or ""
	if tags:find("kwall_slim", 1, true) then
		return tags:find("with_ssh", 1, true) ~= nil
	end
	return true
end

function get_total_ram_mb()
	local meminfo = fs.readfile("/proc/meminfo") or ""
	local kb = tonumber(meminfo:match("MemTotal:%s*(%d+)")) or 0
	if kb <= 0 then return 512 end
	return math.floor(kb / 1024 + 0.5)
end

function get_live_switch_candidates(seed_ids, max_count)
	local ram_mb = get_total_ram_mb()
	local def_max = (ram_mb <= 256) and 10 or 24
	max_count = tonumber(max_count) or def_max
	local rtt_map = read_smart_rtt_map("socks_failover")
	local out, seen = {}, {}

	local function try_push(nid)
		if not nid or nid == "" or seen[nid] or #out >= max_count then return end
		local sec = uci_get_c(nid)
		if is_singbox_hot_preloadable(sec) then
			seen[nid] = true
			out[#out + 1] = nid
		end
	end

	if type(seed_ids) == "table" then
		for _, sid in ipairs(seed_ids) do
			try_push(sid)
		end
	elseif type(seed_ids) == "string" and seed_ids ~= "" then
		try_push(seed_ids)
	end

	local scored = {}
	local idx = 0
	uci_foreach_c("nodes", function(sec)
		local nid = sec[".name"]
		if nid and not seen[nid] and is_singbox_hot_preloadable(sec) then
			idx = idx + 1
			local rec = rtt_map[nid]
			local rtt = (rec and rec.stage ~= "fail" and rec.rtt and rec.rtt > 0) and rec.rtt or 99999
			local fail_flag = (rec and rec.stage == "fail") and 1 or 0
			scored[#scored + 1] = { id = nid, idx = idx, rtt = rtt, fail_flag = fail_flag }
		end
	end)
	table.sort(scored, function(a, b)
		if a.fail_flag ~= b.fail_flag then return a.fail_flag < b.fail_flag end
		if a.rtt ~= b.rtt then return a.rtt < b.rtt end
		return a.idx < b.idx
	end)
	for _, item in ipairs(scored) do
		if #out >= max_count then break end
		try_push(item.id)
	end
	return out
end

function singbox_has_clash_api(bin_path)
	local is_default_bin = (not bin_path or bin_path == "" or bin_path == get_app_path("sing-box"))
	if is_default_bin then
		local cached = get_cache_var("SINGBOX_CLASH_API")
		if cached == "1" then return true end
		if cached == "0" then return false end
	end
	local bin = bin_path
	if not bin or bin == "" then
		bin = finded_com("sing-box")
	end
	if not bin or bin == "" then
		return false
	end
	local ver = get_app_version("sing-box", bin)
	if not check_singbox_version(ver) then
		if is_default_bin then
			set_cache_var("SINGBOX_CLASH_API", "0")
		end
		return false
	end
	local tags
	if is_default_bin then
		tags = get_singbox_tags()
	else
		local _, t = get_bin_version_cache(bin, com["sing-box"].cmd_version, true)
		tags = t or ""
	end
	local ok = (tags or ""):find("with_clash_api", 1, true) ~= nil
	if is_default_bin then
		set_cache_var("SINGBOX_CLASH_API", ok and "1" or "0")
	end
	return ok
end

function get_clash_api_candidates(main_node, max_count)
	local ram_mb = get_total_ram_mb()
	local def_max = (ram_mb <= 256) and 12 or 24
	max_count = tonumber(max_count) or def_max
	local pool = get_failover_backup_nodes_list(main_node, true)
	local rtt_map = read_smart_rtt_map("socks_failover")
	local out = {}
	local seen = {}

	local function try_push(nid)
		if not nid or nid == "" or seen[nid] or #out >= max_count then return end
		local sec = uci_get_c(nid)
		if is_singbox_hot_preloadable(sec) then
			seen[nid] = true
			out[#out + 1] = nid
		end
	end

	if main_node and main_node ~= "" then
		try_push(main_node)
	end

	local scored = {}
	for idx, nid in ipairs(pool) do
		if not seen[nid] then
			local sec = uci_get_c(nid)
			if is_singbox_hot_preloadable(sec) then
				local rec = rtt_map[nid]
				local rtt = (rec and rec.stage ~= "fail" and rec.rtt and rec.rtt > 0) and rec.rtt or 99999
				local fail_flag = (rec and rec.stage == "fail") and 1 or 0
				scored[#scored + 1] = { id = nid, idx = idx, rtt = rtt, fail_flag = fail_flag }
			end
		end
	end
	table.sort(scored, function(a, b)
		if a.fail_flag ~= b.fail_flag then return a.fail_flag < b.fail_flag end
		if a.rtt ~= b.rtt then return a.rtt < b.rtt end
		return a.idx < b.idx
	end)
	for _, item in ipairs(scored) do
		if #out >= max_count then break end
		try_push(item.id)
	end
	return out
end

function is_udp_only_node(sec)
	if not sec then return false end
	local ntype = (sec.type or ""):lower()
	local proto = (sec.protocol or ""):lower()
	if ntype == "hysteria2" or ntype == "tuic" or ntype == "wireguard" then
		return true
	end
	if proto == "hysteria2" or proto == "tuic" or proto == "wireguard" or proto == "warp" or proto == "masque" then
		return true
	end
	return false
end

-- Concurrent non-blocking TCP handshake prober under DIRECT_GID (immune to transparent proxy self-hijack).
-- Uses built-in nixio.socket + nixio.poll inside a single forked child; falls back to tcping if nixio.socket is absent.
local function nixio_poll_tcp_batch_in_proc(items, timeout_ms)
	local res = {}
	if type(nixio) ~= "table" or type(nixio.socket) ~= "function" or type(nixio.poll) ~= "function" or type(nixio.poll_flags) ~= "function" then
		return nil
	end
	timeout_ms = tonumber(timeout_ms) or 500
	local out_flag = nixio.poll_flags("out")
	local active = {}
	local t_deadline = read_monotonic_ms() + timeout_ms

	for _, item in ipairs(items) do
		local ip = item.ip
		local port = tonumber(item.port)
		if ip and ip ~= "" and port and port >= 1 and port <= 65535 then
			local fam = datatypes.ip6addr(ip) and "inet6" or "inet"
			local ok_s, sock = pcall(nixio.socket, fam, "stream")
			if ok_s and sock then
				pcall(function() sock:setblocking(false) end)
				local t0 = read_monotonic_ms()
				local ok_c, conn_ret = pcall(function() return sock:connect(ip, port) end)
				if ok_c and conn_ret == true then
					res[item.id] = math.max(1, read_monotonic_ms() - t0)
					pcall(function() sock:close() end)
				elseif ok_c then
					active[#active + 1] = { fd = sock, events = out_flag, id = item.id, t0 = t0 }
				else
					res[item.id] = 0
					pcall(function() sock:close() end)
				end
			else
				res[item.id] = 0
			end
		else
			res[item.id] = 0
		end
	end

	while #active > 0 do
		local rem = t_deadline - read_monotonic_ms()
		if rem <= 0 then break end
		local ok_p, ready = pcall(nixio.poll, active, math.min(rem, 120))
		local now_ms = read_monotonic_ms()
		if not ok_p then break end
		if ready and ready > 0 then
			local next_active = {}
			for _, ent in ipairs(active) do
				if ent.revents and ent.revents ~= 0 then
					local fl = nixio.poll_flags(ent.revents) or {}
					local ok_err, serr = pcall(function() return ent.fd:getopt("socket", "error") end)
					local ok_peer, peer_ip = pcall(function() return ent.fd:getpeername() end)
					if not fl.err and not fl.hup and not fl.nval and (not ok_err or serr == 0 or serr == nil) and ok_peer and peer_ip then
						res[ent.id] = math.max(1, now_ms - ent.t0)
					else
						res[ent.id] = 0
					end
					pcall(function() ent.fd:close() end)
				else
					ent.revents = nil
					next_active[#next_active + 1] = ent
				end
			end
			active = next_active
		end
	end

	for _, ent in ipairs(active) do
		if res[ent.id] == nil then res[ent.id] = 0 end
		pcall(function() ent.fd:close() end)
	end
	return res
end

function probe_tcp_endpoints_concurrent(items, timeout_ms)
	local results = {}
	if type(items) ~= "table" or #items == 0 then
		return results, true
	end
	timeout_ms = tonumber(timeout_ms) or 550

	-- Optional test hook for deterministic unit tests without live network sockets
	if type(_G._KWALL_TEST_TCP_PROBER) == "function" then
		return _G._KWALL_TEST_TCP_PROBER(items, timeout_ms), true
	end

	local has_nixio_sock = (type(nixio) == "table" and type(nixio.socket) == "function" and type(nixio.poll) == "function" and type(nixio.fork) == "function" and type(nixio.pipe) == "function")
	if has_nixio_sock then
		local rfd, wfd = nixio.pipe()
		if rfd and wfd then
			local pid = nixio.fork()
			if pid == 0 then
				rfd:close()
				pcall(nixio.setgid, DIRECT_GID)
				local sub_res = nixio_poll_tcp_batch_in_proc(items, timeout_ms) or {}
				local out_lines = {}
				for _, it in ipairs(items) do
					out_lines[#out_lines + 1] = tostring(it.id) .. "=" .. tostring(sub_res[it.id] or 0)
				end
				wfd:write(table.concat(out_lines, "\n"))
				wfd:close()
				os.exit(0)
			elseif pid and pid > 0 then
				wfd:close()
				local chunks = {}
				while true do
					local buf = rfd:read(4096)
					if not buf or #buf == 0 then break end
					chunks[#chunks + 1] = buf
				end
				rfd:close()
				pcall(nixio.waitpid, pid)
				local payload = table.concat(chunks)
				for k, v in payload:gmatch("([^=\r\n]+)=(%d+)") do
					results[k] = tonumber(v) or 0
				end
				return results, true
			else
				rfd:close()
				wfd:close()
			end
		end
	end

	-- Fallback to parallel tcping if nixio.socket was unavailable
	local has_tcping = (sys.exec("command -v tcping 2>/dev/null") or "") ~= ""
	if has_tcping and type(nixio) == "table" and type(nixio.fork) == "function" and type(nixio.pipe) == "function" then
		local batch_size = 8
		for bstart = 1, #items, batch_size do
			local workers = {}
			for i = bstart, math.min(bstart + batch_size - 1, #items) do
				local item = items[i]
				if item.ip then
					local rfd, wfd = nixio.pipe()
					if rfd and wfd then
						local pid = nixio.fork()
						if pid == 0 then
							rfd:close()
							pcall(nixio.setgid, DIRECT_GID)
							local t0 = read_monotonic_ms()
							local cmd = string.format("tcping -q -c 1 -i 1 -t 1 -p %d %s 2>&1", item.port, util.shellquote(item.ip))
							local ph = io.popen(cmd)
							local out = ph and ph:read("*a") or ""
							if ph then ph:close() end
							local elapsed = math.max(1, read_monotonic_ms() - t0)
							local parsed = tonumber(out:match("time=([%d%.]+)"))
							local ms = 0
							if parsed then
								ms = math.max(1, math.floor(parsed + 0.5))
							elseif out:find("open", 1, true) or out:find("0% packet loss", 1, true) or out:find("1 successful", 1, true) then
								ms = elapsed
							end
							wfd:write(tostring(ms))
							wfd:close()
							os.exit(0)
						elseif pid and pid > 0 then
							wfd:close()
							workers[#workers + 1] = { pid = pid, rfd = rfd, id = item.id }
						else
							rfd:close()
							wfd:close()
						end
					end
				else
					results[item.id] = 0
				end
			end
			for _, w in ipairs(workers) do
				local buf = w.rfd:read(64) or "0"
				w.rfd:close()
				pcall(nixio.waitpid, w.pid)
				results[w.id] = tonumber(buf) or 0
			end
		end
		return results, true
	end
	return results, false
end

function arm_quickstart_calibration(node_id)
	pcall(function()
		fs.mkdirr(CACHE_PATH)
		fs.writefile(CACHE_PATH .. "/quickstart_calibrate.flag", tostring(os.time() or 0) .. "|" .. tostring(node_id or ""))
	end)
end

function save_quickstart_summary(info)
	if type(info) ~= "table" then return end
	pcall(function()
		fs.mkdirr(CACHE_PATH)
		fs.writefile(CACHE_PATH .. "/quickstart_last.json", jsonc.stringify(info))
	end)
end

function is_hk_node(remarks)
	local r = trim(tostring(remarks or ""))
	if r == "" then return false end
	if r:find("香港", 1, true) or r:find("🇭🇰", 1, true)
		or r:find("深港", 1, true) or r:find("广港", 1, true) or r:find("粤港", 1, true) or r:find("粵港", 1, true)
		or r:find("沪港", 1, true) or r:find("京港", 1, true)
		or r:find("港线", 1, true) or r:find("港专", 1, true) or r:find("港專", 1, true)
		or r:match("^港[%d%-%s_%[%(IebB]") ~= nil
		or r:match("[%s%[%(%-_|]港[%d%-%s_%]%)IebB]") ~= nil then
		return true
	end
	local rl = " " .. r:lower() .. " "
	if rl:find("hong kong", 1, true) or rl:find("hongkong", 1, true)
		or rl:match("[^%a]hk[^%a]") or rl:match("[^%a]hkg[^%a]")
		or rl:match("[^%a]hkt[^%a]") or rl:match("[^%a]hkbn[^%a]") or rl:match("[^%a]hgc[^%a]") then
		return true
	end
	return false
end

-- Score regional & dedicated-line latency affinity for initial quickstart node selection.
-- Outbound tiers: 0 = Hong Kong (top priority), 1 = nearby Asia/IEPL, 2 = standard, 3 = ultra-distant.
function score_quickstart_affinity(remarks, returnhome)
	local r = tostring(remarks or "")
	local rl = " " .. r:lower() .. " "
	if returnhome then
		if r:find("中国", 1, true) or r:find("大陆", 1, true) or r:find("国内", 1, true) or r:find("回国", 1, true)
			or r:find("上海", 1, true) or r:find("北京", 1, true) or r:find("广州", 1, true) or r:find("深圳", 1, true)
			or r:find("杭州", 1, true) or r:find("江苏", 1, true) or r:find("浙江", 1, true) or r:find("🇨🇳", 1, true)
			or r:find("专线", 1, true) or rl:find("china", 1, true) or rl:find("bgp", 1, true)
			or rl:match("[^%a]cn[^%a]") then
			return 1, 0
		end
		return 2, 35
	end

	-- Outbound mode: Tier 0 Hong Kong (always preferred first when available & reachable)
	if is_hk_node(r) then
		return 0, 0
	end

	-- Outbound mode: Tier 3 ultra-distant regions (high physical RTT even via domestic relay entry)
	if r:find("阿根廷", 1, true) or r:find("巴西", 1, true) or r:find("智利", 1, true) or r:find("南非", 1, true)
		or r:find("尼日利亚", 1, true) or r:find("土耳其", 1, true) or r:find("埃及", 1, true) or r:find("秘鲁", 1, true)
		or r:find("哥伦比亚", 1, true) or r:find("🇦🇷", 1, true) or r:find("🇧🇷", 1, true) or r:find("🇿🇦", 1, true)
		or r:find("🇹🇷", 1, true) or rl:find("argentina", 1, true) or rl:find("brazil", 1, true)
		or rl:find("chile", 1, true) or rl:find("south africa", 1, true) or rl:find("nigeria", 1, true)
		or rl:find("turkey", 1, true) then
		return 3, 90
	end

	-- Outbound mode: Tier 1 other nearby Asia-Pacific hubs & IEPL/IPLC dedicated lines
	if r:find("台湾", 1, true) or r:find("臺灣", 1, true) or r:find("新加坡", 1, true)
		or r:find("狮城", 1, true) or r:find("日本", 1, true) or r:find("东京", 1, true) or r:find("大阪", 1, true)
		or r:find("韩国", 1, true) or r:find("韓國", 1, true) or r:find("首尔", 1, true) or r:find("澳门", 1, true)
		or r:find("澳門", 1, true) or r:find("专线", 1, true) or r:find("專線", 1, true)
		or r:find("🇹🇼", 1, true) or r:find("🇸🇬", 1, true) or r:find("🇯🇵", 1, true)
		or r:find("🇰🇷", 1, true) or r:find("🇲🇴", 1, true)
		or rl:find("taiwan", 1, true) or rl:find("singapore", 1, true)
		or rl:find("japan", 1, true) or rl:find("tokyo", 1, true) or rl:find("osaka", 1, true)
		or rl:find("korea", 1, true) or rl:find("seoul", 1, true)
		or rl:find("iepl", 1, true) or rl:find("iplc", 1, true)
		or rl:match("[^%a]tw[^%a]") or rl:match("[^%a]sg[^%a]")
		or rl:match("[^%a]jp[^%a]") or rl:match("[^%a]kr[^%a]") then
		return 1, 0
	end

	return 2, 35
end

function resolve_hosts_parallel_cached(hosts)
	local now = os.time() or 0
	local dns_cache_file = TMP_PATH .. "/smart_dns_cache.txt"
	local dns_cache = {}
	if fs.access(dns_cache_file) then
		for line in (fs.readfile(dns_cache_file) or ""):gmatch("[^\r\n]+") do
			local h, ip, exp = line:match("^([^|]+)|([^|]+)|(%d+)$")
			local exp_num = tonumber(exp) or 0
			if h and ip and exp_num > now then
				dns_cache[h] = { ip = ip, exp = exp_num }
			end
		end
	end

	local resolved_map = {}
	local todo = {}
	local seen_todo = {}
	for _, raw_h in ipairs(hosts) do
		local host = trim(tostring(raw_h or "")):gsub("^%[(.-)%]$", "%1")
		if host ~= "" then
			if datatypes.ip4addr(host) or datatypes.ip6addr(host) then
				resolved_map[raw_h] = host
			elseif dns_cache[host] then
				resolved_map[raw_h] = dns_cache[host].ip
			elseif not seen_todo[host] and #todo < 12 then
				seen_todo[host] = true
				todo[#todo + 1] = host
			end
		end
	end

	local dns_dirty = false
	if #todo > 0 then
		if type(_G._KWALL_TEST_DNS_RESOLVER) == "function" then
			for _, h in ipairs(todo) do
				local ip = _G._KWALL_TEST_DNS_RESOLVER(h)
				if ip and ip ~= "" then
					dns_cache[h] = { ip = ip, exp = now + 600 }
					dns_dirty = true
				end
			end
		elseif type(nixio) == "table" and type(nixio.fork) == "function" and type(nixio.pipe) == "function" then
			local workers = {}
			local local_dns = get_cache_var("LOCAL_DNS") or "223.5.5.5"
			local first_dns = (split(local_dns, ",")[1] or "223.5.5.5"):gsub("#", ":")
			for _, h in ipairs(todo) do
				local rfd, wfd = nixio.pipe()
				if rfd and wfd then
					local pid = nixio.fork()
					if pid == 0 then
						rfd:close()
						pcall(nixio.setgid, DIRECT_GID)
						local ph = io.popen("LC_ALL=C busybox nslookup " .. util.shellquote(h) .. " " .. util.shellquote(first_dns) .. " 2>/dev/null")
						local out = ph and ph:read("*a") or ""
						if ph then ph:close() end
						local answer = false
						local found_ip = ""
						for ln in out:gmatch("[^\r\n]+") do
							if ln:match("^%s*Name:") then answer = true end
							local ip = answer and ln:match("^%s*Address%s*%d*:%s*(%S+)")
							if ip and (datatypes.ip4addr(ip) or datatypes.ip6addr(ip)) then
								found_ip = ip
								break
							end
						end
						wfd:write(found_ip)
						wfd:close()
						os.exit(0)
					elseif pid and pid > 0 then
						wfd:close()
						workers[#workers + 1] = { pid = pid, rfd = rfd, host = h }
					else
						rfd:close()
						wfd:close()
					end
				end
			end
			local wait_deadline = read_monotonic_ms() + 850
			for _, w in ipairs(workers) do
				local wpid = nixio.waitpid(w.pid, "nohang")
				while not wpid and read_monotonic_ms() < wait_deadline do
					if nixio.nanosleep then nixio.nanosleep(0, 25000000) end
					wpid = nixio.waitpid(w.pid, "nohang")
				end
				if not wpid then
					pcall(nixio.kill, w.pid, 9)
					pcall(nixio.waitpid, w.pid)
				else
					local ip = trim(w.rfd:read(128) or "")
					if ip ~= "" and (datatypes.ip4addr(ip) or datatypes.ip6addr(ip)) then
						dns_cache[w.host] = { ip = ip, exp = now + 600 }
						dns_dirty = true
					end
				end
				w.rfd:close()
			end
		else
			for _, h in ipairs(todo) do
				local ips = resolve_domain(h)
				if ips and ips[1] then
					dns_cache[h] = { ip = ips[1], exp = now + 600 }
					dns_dirty = true
				end
			end
		end
	end

	for _, raw_h in ipairs(hosts) do
		if not resolved_map[raw_h] then
			local host = trim(tostring(raw_h or "")):gsub("^%[(.-)%]$", "%1")
			if dns_cache[host] then
				resolved_map[raw_h] = dns_cache[host].ip
			end
		end
	end

	if dns_dirty then
		pcall(function()
			local lines = {}
			for h, rec in pairs(dns_cache) do
				lines[#lines + 1] = string.format("%s|%s|%d", h, rec.ip, rec.exp)
			end
			fs.mkdirr(TMP_PATH)
			fs.writefile(dns_cache_file, table.concat(lines, "\n") .. "\n")
		end)
	end
	return resolved_map
end

-- Two-Stage Quickstart Stage 1: Sub-second regional-affinity + concurrent non-blocking TCP selection.
-- Returns: chosen_node, chosen_rtt_ms (or nil if unprobed/UDP), stats_tbl
function select_optimal_quickstart_node(exclude_id, prefer_groups)
	local exclude_lookup = {}
	if type(exclude_id) == "table" then
		for _, v in ipairs(exclude_id) do exclude_lookup[v] = true end
	elseif type(exclude_id) == "string" and exclude_id ~= "" then
		exclude_lookup[exclude_id] = true
	end

	local avail_cache = {}
	local valid_nodes = get_valid_nodes()
	local rh_mode = is_returnhome_mode()

	local function collect_candidates(only_preferred)
		local std_list, high_mult_list, raw_fallback = {}, {}, nil
		for idx, e in ipairs(valid_nodes) do
			if e.node_type == "normal" and not exclude_lookup[e[".name"]]
				and (not only_preferred or (e.group and prefer_groups[e.group:lower()])) then
				local t = e.type or ""
				if avail_cache[t] == nil then
					avail_cache[t] = is_node_type_available(t)
				end
				if avail_cache[t] then
					if not raw_fallback then raw_fallback = e end
					local addr = trim(e.address or "")
					local rmk = e.remarks or ""
					if (is_auto_endpoint_node(e) or (addr ~= "" and addr ~= "127.0.0.1" and addr ~= "0.0.0.0" and addr ~= "::" and addr ~= "::1"))
						and not is_failover_info_node(rmk) then
						local tier, pen = score_quickstart_affinity(rmk, rh_mode)
						local entry = { node = e, idx = idx, tier = tier, penalty = pen }
						if not is_high_multiplier_node(rmk) then
							std_list[#std_list + 1] = entry
						else
							high_mult_list[#high_mult_list + 1] = entry
						end
					end
				end
			end
		end
		if #std_list > 0 then return std_list end
		if #high_mult_list > 0 then return high_mult_list end
		if raw_fallback then return { { node = raw_fallback, idx = 1, tier = 2, penalty = 35 } } end
		return {}
	end

	local pool = {}
	if type(prefer_groups) == "table" and next(prefer_groups) then
		pool = collect_candidates(true)
	end
	if #pool == 0 then
		pool = collect_candidates(false)
	end
	if #pool == 0 then
		return nil, nil, { total = 0, probed = 0, alive = 0 }
	end

	-- Fast path 0: Reuse fresh real HTTP URLTest measurements (e.g. just completed by run_subscription_post_workflow)
	local dcache = (type(read_delays_cache) == "function") and read_delays_cache() or nil
	if type(dcache) == "table" and next(dcache) then
		local now_dc = os.time() or 0
		local url_alive_cnt, url_probed_cnt = 0, 0
		local url_best_hk, url_best_hk_ms = nil, 999999
		local url_best_any, url_best_any_ms, url_best_any_sc = nil, nil, 999999
		for _, ent in ipairs(pool) do
			local nid = ent.node and ent.node[".name"]
			local drec = nid and dcache[nid] or nil
			if type(drec) == "table" and (now_dc - (tonumber(drec.ts) or 0)) <= 300 then
				url_probed_cnt = url_probed_cnt + 1
				local dms = (drec.code == "ok") and tonumber(drec.ms) or nil
				if dms and dms > 0 then
					url_alive_cnt = url_alive_cnt + 1
					if ent.tier == 0 then
						if dms < url_best_hk_ms or (dms == url_best_hk_ms and ent.idx < url_best_hk.idx) then
							url_best_hk_ms = dms
							url_best_hk = ent
						end
					end
					local sc = dms + (ent.penalty or 0)
					if sc < url_best_any_sc or (sc == url_best_any_sc and ent.idx < url_best_any.idx) then
						url_best_any_sc = sc
						url_best_any_ms = dms
						url_best_any = ent
					end
				end
			end
		end
		if url_alive_cnt > 0 and (url_best_hk or url_best_any) then
			local pick = url_best_hk or url_best_any
			local pick_ms = url_best_hk and url_best_hk_ms or url_best_any_ms
			return pick.node, pick_ms, {
				total = #pool,
				probed = url_probed_cnt,
				alive = url_alive_cnt,
				rtt = pick_ms,
				mode = "http_urltest_optimal",
			}
		end
	end

	-- Fast path 1: single imported node needs 0ms probing
	if #pool == 1 then
		return pool[1].node, nil, { total = 1, probed = 0, alive = 1, mode = "single" }
	end

	-- Sort pool by regional affinity tier first, preserving subscription order within each tier
	local sorted_pool = {}
	for i, it in ipairs(pool) do sorted_pool[i] = it end
	table.sort(sorted_pool, function(a, b)
		if a.tier ~= b.tier then return a.tier < b.tier end
		return a.idx < b.idx
	end)

	-- Split TCP-probable vs UDP-only nodes (Tier 0 = Hong Kong, Tier 1 = nearby Asia, Tier 2/3 = others)
	local hk_tcp, tier1_tcp, other_tcp, best_non_tcp = {}, {}, {}, nil
	for _, entry in ipairs(sorted_pool) do
		local nd = entry.node
		local port_num = tonumber(nd.port)
		if port_num and port_num >= 1 and port_num <= 65535 and not is_placeholder_node_addr(nd.address)
			and (not nd.chain_proxy or nd.chain_proxy == "") and not is_udp_only_node(nd) then
			if entry.tier == 0 then
				hk_tcp[#hk_tcp + 1] = entry
			elseif entry.tier == 1 then
				tier1_tcp[#tier1_tcp + 1] = entry
			else
				other_tcp[#other_tcp + 1] = entry
			end
		elseif not best_non_tcp then
			best_non_tcp = entry
		end
	end

	-- If Hong Kong exists ONLY as UDP nodes (e.g. Hysteria2 / TUIC HK + VLESS US), honor HK priority immediately
	-- and let Stage-2 HTTP 204 background calibration verify end-to-end connectivity!
	if #hk_tcp == 0 and best_non_tcp and best_non_tcp.tier == 0 then
		return best_non_tcp.node, nil, { total = #pool, probed = 0, alive = 0, mode = "hk_udp_priority" }
	end

	local function sample_evenly(list, limit)
		if limit <= 0 or #list == 0 then return {} end
		if #list <= limit then
			local cp = {}
			for i = 1, #list do cp[i] = list[i] end
			return cp
		end
		local out, used = {}, {}
		for i = 0, limit - 1 do
			local pos = math.floor(i * (#list - 1) / math.max(1, limit - 1)) + 1
			if not used[pos] then
				used[pos] = true
				out[#out + 1] = list[pos]
			end
		end
		return out
	end

	local max_probes = 20
	local selected_entries = {}
	if #hk_tcp > 0 then
		local non_hk_cnt = #tier1_tcp + #other_tcp
		local hk_quota = (non_hk_cnt > 0) and math.min(15, max_probes) or max_probes
		for _, e in ipairs(sample_evenly(hk_tcp, hk_quota)) do
			selected_entries[#selected_entries + 1] = e
		end
	end
	local rem_quota = max_probes - #selected_entries
	if rem_quota > 0 and #tier1_tcp > 0 then
		local t1_quota = (#other_tcp > 0 and #hk_tcp == 0) and math.min(14, rem_quota) or rem_quota
		for _, e in ipairs(sample_evenly(tier1_tcp, t1_quota)) do
			selected_entries[#selected_entries + 1] = e
		end
		rem_quota = max_probes - #selected_entries
	end
	if rem_quota > 0 and #other_tcp > 0 then
		for _, e in ipairs(sample_evenly(other_tcp, rem_quota)) do
			selected_entries[#selected_entries + 1] = e
		end
	end

	if #selected_entries == 0 then
		return sorted_pool[1].node, nil, { total = #pool, probed = 0, alive = 0, mode = "affinity_udp" }
	end

	local unique_hosts = {}
	for _, ent in ipairs(selected_entries) do
		unique_hosts[#unique_hosts + 1] = trim(ent.node.address or "")
	end
	local host_ips = resolve_hosts_parallel_cached(unique_hosts)

	local probe_items = {}
	local entry_by_id = {}
	for _, ent in ipairs(selected_entries) do
		local nid = ent.node[".name"]
		local addr = trim(ent.node.address or "")
		entry_by_id[nid] = ent
		probe_items[#probe_items + 1] = {
			id = nid,
			address = addr,
			ip = host_ips[addr],
			port = tonumber(ent.node.port),
		}
	end

	local tcp_results, probe_ran = probe_tcp_endpoints_concurrent(probe_items, 500)
	if not probe_ran then
		return sorted_pool[1].node, nil, { total = #pool, probed = 0, alive = 0, mode = "affinity" }
	end

	-- Seed initial Stage-1 RTTs into CACHE_PATH/quickstart_seed.rtt (survives app.sh restart!) and TMP_PATH
	local now = os.time() or 0
	local tstr = os.date("%H:%M:%S")
	local seed_lines = {}
	local best_hk_entry, best_hk_rtt = nil, 999999
	local best_entry, best_rtt, best_score = nil, nil, 999999
	local alive_cnt = 0

	for _, it in ipairs(probe_items) do
		local ms = tonumber(tcp_results[it.id]) or 0
		local ent = entry_by_id[it.id]
		if ms > 0 and ent then
			alive_cnt = alive_cnt + 1
			seed_lines[#seed_lines + 1] = string.format("%s|%d|tcp|%s|%d", it.id, ms, tstr, now)
			if ent.tier == 0 then
				if ms < best_hk_rtt or (ms == best_hk_rtt and ent.idx < best_hk_entry.idx) then
					best_hk_rtt = ms
					best_hk_entry = ent
				end
			end
			local eff_score = ms + (ent.penalty or 0)
			if eff_score < best_score or (eff_score == best_score and ent.idx < best_entry.idx) then
				best_score = eff_score
				best_rtt = ms
				best_entry = ent
			end
		else
			seed_lines[#seed_lines + 1] = string.format("%s|0|fail|%s|%d", it.id, tstr, now)
		end
	end

	if #seed_lines > 0 then
		pcall(function()
			local payload = table.concat(seed_lines, "\n") .. "\n"
			fs.mkdirr(CACHE_PATH)
			fs.writefile(CACHE_PATH .. "/quickstart_seed.rtt", payload)
			fs.mkdirr(TMP_PATH)
			fs.writefile(TMP_PATH .. "/socks_auto_switch_socks_failover.rtt", payload)
		end)
	end

	-- Strictly prefer reachable Hong Kong nodes first whenever available!
	if best_hk_entry then
		return best_hk_entry.node, best_hk_rtt, {
			total = #pool,
			probed = #probe_items,
			alive = alive_cnt,
			rtt = best_hk_rtt,
			mode = "hk_tcp_optimal",
		}
	end

	-- If all probed HK TCP nodes timed out, check if an HK UDP node exists before falling back to non-HK TCP
	if best_non_tcp and best_non_tcp.tier == 0 then
		return best_non_tcp.node, nil, {
			total = #pool,
			probed = #probe_items,
			alive = alive_cnt,
			mode = "hk_udp_fallback",
		}
	end

	if best_entry then
		return best_entry.node, best_rtt, {
			total = #pool,
			probed = #probe_items,
			alive = alive_cnt,
			rtt = best_rtt,
			mode = "tcp_optimal",
		}
	end

	-- If all TCP probes timed out (e.g. UDP-preferred network or UDP nodes present), prefer Tier-1 UDP node or Tier-1 first node
	local fallback_node = (best_non_tcp and best_non_tcp.node) or sorted_pool[1].node
	return fallback_node, nil, {
		total = #pool,
		probed = #probe_items,
		alive = 0,
		mode = best_non_tcp and "udp_fallback" or "affinity_fallback",
	}
end

-- Stage 1 Direct WAN pre-screening (immune to localhost_proxy & FakeDNS via DIRECT_GID)
function smart_prescreen_nodes(id, top_n, skip_node, ignore_cd, prefer_hk)
	id = trim(id or "socks_failover")
	top_n = tonumber(top_n) or 4
	skip_node = trim(skip_node or "")
	local force_no_cd = (tostring(ignore_cd or "") == "1")
	local hk_first = (tostring(prefer_hk or "") == "1") and not is_returnhome_mode()
	local now = os.time() or 0

	local pool = {}
	if id == "socks_failover" then
		pool = get_failover_pool_nodes()
	else
		local raw_str = get_socks_backup_nodes(id)
		for nid in tostring(raw_str or ""):gmatch("%S+") do
			pool[#pool + 1] = nid
		end
	end
	if #pool == 0 then return "" end

	local cd_map = {}
	if not force_no_cd then
		local cd_file = TMP_PATH .. "/socks_auto_switch_" .. id .. ".cd"
		if fs.access(cd_file) then
			for line in (fs.readfile(cd_file) or ""):gmatch("[^\r\n]+") do
				local nid, _, until_ts = line:match("^([^|]+)|([^|]*)|(.*)$")
				local u = tonumber(until_ts) or 0
				if nid and u > now then
					cd_map[nid] = u
				end
			end
		end
	end

	local eligible = {}
	for _, nid in ipairs(pool) do
		if nid ~= skip_node and not cd_map[nid] then
			eligible[#eligible + 1] = nid
		end
	end
	-- If all nodes were cooled down (e.g. after temporary WAN outage), ignore cooldown
	if #eligible == 0 then
		for _, nid in ipairs(pool) do
			if nid ~= skip_node then
				eligible[#eligible + 1] = nid
			end
		end
	end
	if #eligible == 0 then return "" end

	local fav_first = (id == "socks_failover") and (uci_get_c("@global[0]", "failover_fav_first") == "1")
	local rtt_map = read_smart_rtt_map(id)
	local tcp_all, udp_all = {}, {}
	local hk_map, fav_map = {}, {}
	for _, nid in ipairs(eligible) do
		local sec = uci_get_c(nid)
		if sec and sec[".type"] == "nodes" then
			if hk_first and is_hk_node(sec.remarks) then
				hk_map[nid] = true
			end
			if fav_first and sec.is_fav == "1" then
				fav_map[nid] = true
			end
			local port_num = tonumber(sec.port)
			if port_num and port_num >= 1 and port_num <= 65535 and not is_placeholder_node_addr(sec.address) and (not sec.chain_proxy or sec.chain_proxy == "") and not is_udp_only_node(sec) then
				tcp_all[#tcp_all + 1] = { id = nid, address = trim(sec.address), port = port_num, is_hk = hk_map[nid] or false, is_fav = fav_map[nid] or false }
			else
				udp_all[#udp_all + 1] = nid
			end
		end
	end

	-- Cap per-round TCP probes to 32 nodes using Fav-first / HK-first (when requested) + cached-best + rotating cursor
	local tcp_cands = {}
	if #tcp_all <= 32 then
		tcp_cands = tcp_all
	else
		local picked = {}
		if fav_first then
			for _, item in ipairs(tcp_all) do
				if item.is_fav and #tcp_cands < 20 then
					tcp_cands[#tcp_cands + 1] = item
					picked[item.id] = true
				end
			end
		end
		if hk_first then
			for _, item in ipairs(tcp_all) do
				if item.is_hk and not picked[item.id] and #tcp_cands < 24 then
					tcp_cands[#tcp_cands + 1] = item
					picked[item.id] = true
				end
			end
		end
		local with_rtt = {}
		for _, item in ipairs(tcp_all) do
			local r = rtt_map[item.id]
			if r and r.rtt and r.rtt > 0 then
				with_rtt[#with_rtt + 1] = { item = item, rtt = r.rtt }
			end
		end
		table.sort(with_rtt, function(a, b) return a.rtt < b.rtt end)
		for i = 1, math.min(12, #with_rtt) do
			tcp_cands[#tcp_cands + 1] = with_rtt[i].item
			picked[with_rtt[i].item.id] = true
		end
		local cur_file = TMP_PATH .. "/socks_auto_switch_" .. id .. ".cursor"
		local cursor = tonumber(fs.readfile(cur_file) or "1") or 1
		if cursor < 1 or cursor > #tcp_all then cursor = 1 end
		local idx = cursor
		local scanned = 0
		while #tcp_cands < 32 and scanned < #tcp_all do
			local cand = tcp_all[idx]
			if not picked[cand.id] then
				tcp_cands[#tcp_cands + 1] = cand
				picked[cand.id] = true
			end
			idx = (idx % #tcp_all) + 1
			scanned = scanned + 1
		end
		fs.mkdirr(TMP_PATH)
		fs.writefile(cur_file, tostring(idx))
	end

	-- Resolve domain hosts under DIRECT_GID (10-minute cache, immune to FakeDNS)
	local dns_cache_file = TMP_PATH .. "/smart_dns_cache.txt"
	local dns_cache = {}
	if fs.access(dns_cache_file) then
		for line in (fs.readfile(dns_cache_file) or ""):gmatch("[^\r\n]+") do
			local h, ip, exp = line:match("^([^|]+)|([^|]+)|(%d+)$")
			local exp_num = tonumber(exp) or 0
			if h and ip and exp_num > now then
				dns_cache[h] = { ip = ip, exp = exp_num }
			end
		end
	end
	local dns_dirty = false
	for _, item in ipairs(tcp_cands) do
		local host = item.address:gsub("^%[(.-)%]$", "%1")
		if datatypes.ip4addr(host) or datatypes.ip6addr(host) then
			item.ip = host
		elseif dns_cache[host] then
			item.ip = dns_cache[host].ip
		else
			local ips = resolve_domain(host)
			if ips and ips[1] then
				item.ip = ips[1]
				dns_cache[host] = { ip = ips[1], exp = now + 600 }
				dns_dirty = true
			end
		end
	end
	if dns_dirty then
		local lines = {}
		for h, rec in pairs(dns_cache) do
			lines[#lines + 1] = string.format("%s|%s|%d", h, rec.ip, rec.exp)
		end
		fs.mkdirr(TMP_PATH)
		fs.writefile(dns_cache_file, table.concat(lines, "\n") .. "\n")
	end

	-- Concurrent non-blocking TCP probe under DIRECT_GID (zero external tcping dependency)
	local tcp_results, probe_ran = probe_tcp_endpoints_concurrent(tcp_cands, 650)
	if not probe_ran then
		local out = {}
		for i = 1, math.min(top_n, #eligible) do
			out[#out + 1] = eligible[i]
		end
		return table.concat(out, " ")
	end

	-- Persist Stage 1 TCP RTTs into .rtt map without overwriting fresh HTTP RTT measurements
	local tstr = os.date("%H:%M:%S")
	for nid, ms in pairs(tcp_results) do
		local prev = rtt_map[nid]
		if ms > 0 then
			if not (prev and prev.stage == "http" and prev.rtt > 0 and (now - (prev.ts or 0)) < 600) then
				rtt_map[nid] = { rtt = ms, stage = "tcp", time = tstr, ts = now }
			end
		else
			if not (prev and prev.stage == "http" and prev.rtt > 0 and (now - (prev.ts or 0)) < 180) then
				rtt_map[nid] = { rtt = 0, stage = "fail", time = tstr, ts = now }
			end
		end
	end
	do
		local rtt_lines = {}
		for nid, rec in pairs(rtt_map) do
			rtt_lines[#rtt_lines + 1] = string.format("%s|%d|%s|%s|%d", nid, rec.rtt or 0, rec.stage or "tcp", rec.time or tstr, rec.ts or now)
		end
		local rtt_payload = table.concat(rtt_lines, "\n") .. "\n"
		fs.mkdirr(TMP_PATH)
		local rtt_file = TMP_PATH .. "/socks_auto_switch_" .. id .. ".rtt"
		local tmp_f = rtt_file .. ".tmp"
		fs.writefile(tmp_f, rtt_payload)
		fs.rename(tmp_f, rtt_file)
		if id == "socks_failover" then
			pcall(function()
				fs.mkdirr(CACHE_PATH)
				fs.writefile(CACHE_PATH .. "/smart_optimal.rtt", rtt_payload)
			end)
		end
	end

	local live_tcp = {}
	for _, item in ipairs(tcp_cands) do
		local ms = tcp_results[item.id] or 0
		if ms > 0 then
			live_tcp[#live_tcp + 1] = { id = item.id, rtt = ms, is_hk = item.is_hk and 1 or 0, is_fav = item.is_fav and 1 or 0 }
		end
	end
	table.sort(live_tcp, function(a, b)
		if fav_first and a.is_fav ~= b.is_fav then return a.is_fav > b.is_fav end
		if hk_first and a.is_hk ~= b.is_hk then return a.is_hk > b.is_hk end
		return a.rtt < b.rtt
	end)

	local shortlist, seen = {}, {}
	for i = 1, math.min(top_n, #live_tcp) do
		shortlist[#shortlist + 1] = live_tcp[i].id
		seen[live_tcp[i].id] = true
	end

	-- Sort UDP-only candidates (Fav first, HK first when requested, then cached HTTP RTT) and include up to 2
	table.sort(udp_all, function(a, b)
		if fav_first then
			local fa = fav_map[a] and 1 or 0
			local fb = fav_map[b] and 1 or 0
			if fa ~= fb then return fa > fb end
		end
		if hk_first then
			local ha = hk_map[a] and 1 or 0
			local hb = hk_map[b] and 1 or 0
			if ha ~= hb then return ha > hb end
		end
		local ra = rtt_map[a] and rtt_map[a].rtt or 0
		local rb = rtt_map[b] and rtt_map[b].rtt or 0
		if ra > 0 and rb > 0 then return ra < rb end
		if ra > 0 then return true end
		if rb > 0 then return false end
		return a < b
	end)
	local udp_added = 0
	for _, nid in ipairs(udp_all) do
		if not seen[nid] then
			shortlist[#shortlist + 1] = nid
			seen[nid] = true
			udp_added = udp_added + 1
			if udp_added >= 2 then break end
		end
	end

	return table.concat(shortlist, " ")
end

function get_socks_backup_nodes(id)
	id = trim(id)
	if id == "" then return "" end
	if id == "socks_failover" then
		local list = get_failover_pool_nodes()
		return table.concat(list, " ")
	end
	local socks = uci_get_c(id)
	if not socks then return "" end
	local valid_nodes = get_valid_nodes()
	local valid_map = {}
	for _, e in ipairs(valid_nodes) do
		if e.node_type == "normal" then
			valid_map[e.id] = e
		end
	end
	local saved_manual = socks.autoswitch_backup_node
	local has_manual = (type(saved_manual) == "table" and #saved_manual > 0)
		or (type(saved_manual) == "string" and trim(saved_manual) ~= "")
	local mode = socks.backup_node_add_mode
	if not mode or mode == "" then
		mode = has_manual and "manual" or "auto"
	end
	local raw = {}
	if mode == "manual" then
		local list = saved_manual or {}
		if type(list) == "string" then list = { list } end
		for _, nid in ipairs(list) do
			if valid_map[nid] then
				raw[#raw + 1] = nid
			end
		end
	else
		local exclude_info = (socks.autoswitch_exclude_info ~= "0")
		local exclude_mult = (socks.autoswitch_exclude_mult == nil) and exclude_info or (socks.autoswitch_exclude_mult ~= "0")
		local cand_ids = {}
		if mode == "batch" then
			local ng = socks.backup_node_group
			if type(ng) == "table" then ng = table.concat(ng, " ") end
			local rule = socks.backup_node_match_rule
			if ng and trim(ng) ~= "" then
				local batch = get_batch_nodes({ node_group = ng, node_match_rule = rule })
				for _, nid in ipairs(batch or {}) do
					if valid_map[nid] then cand_ids[#cand_ids + 1] = nid end
				end
			else
				for _, e in ipairs(valid_nodes) do
					if e.node_type == "normal" and (not e.chain_proxy or e.chain_proxy == "") and match_node_rule(e.remarks or "", rule) then
						cand_ids[#cand_ids + 1] = e.id
					end
				end
			end
		else
			for _, e in ipairs(valid_nodes) do
				if e.node_type == "normal" then
					cand_ids[#cand_ids + 1] = e.id
				end
			end
		end
		local high_mult_raw = {}
		for _, nid in ipairs(cand_ids) do
			local e = valid_map[nid]
			if e then
				local rmk = e.remarks or e.remark or ""
				if not (exclude_info and is_failover_info_node(rmk)) then
					if exclude_mult and is_high_multiplier_node(rmk) then
						if nid ~= socks.node then
							high_mult_raw[#high_mult_raw + 1] = nid
						end
					else
						raw[#raw + 1] = nid
					end
				end
			end
		end
		local has_non_high = false
		for _, nid in ipairs(raw) do
			if nid ~= socks.node then has_non_high = true; break end
		end
		if not has_non_high and #high_mult_raw > 0 then
			raw = high_mult_raw
		end
	end
	local backup_nodes, seen = {}, {}
	for _, nid in ipairs(raw) do
		if nid ~= socks.node and not seen[nid] then
			seen[nid] = true
			backup_nodes[#backup_nodes + 1] = nid
		end
	end
	return table.concat(backup_nodes, " ")
end

function fetch_cert_details(host, port, sni, timeout, http3)
	if not host or host == "" then return nil end
	port = tonumber(port) or 443
	sni = (sni and sni ~= "") and sni or host
	timeout = tonumber(timeout) or 8
	local q_host = util.shellquote(host)
	local q_sni = util.shellquote(sni)
	local addr_host = is_ipv6(host) and ("[" .. get_ipv6_only(host) .. "]") or host
	local q_connect = util.shellquote(addr_host .. ":" .. tostring(port))
	local q_url = util.shellquote("https://" .. addr_host .. ":" .. tostring(port))
	local function run_with_timeout(sec, body_cmd)
		sec = math.max(1, math.floor(tonumber(sec) or 5))
		if fs.access("/usr/bin/timeout") or fs.access("/bin/timeout") then
			return string.format("timeout %d %s", sec, body_cmd)
		end
		return string.format("( %s ) & _tp=$!; ( sleep %d; kill -9 $_tp 2>/dev/null ) & _wp=$!; wait $_tp 2>/dev/null; kill -9 $_wp 2>/dev/null", body_cmd, sec)
	end
	local function curl_supports_h3_certs()
		local cv = (sys.exec("curl --version 2>/dev/null") or ""):lower()
		if not cv:find("http3", 1, true) then return false end
		return (cv:find("openssl", 1, true) or cv:find("gnutls", 1, true) or cv:find("quictls", 1, true) or cv:find("boringssl", 1, true) or cv:find("libressl", 1, true)) ~= nil
	end
	local awk_first_cert = "awk 'BEGIN{c=0}/BEGIN CERT/{c++} c==1{print} /END CERT/{if(c==1)exit}'"
	local pem = ""
	if http3 and curl_supports_h3_certs() then
		local h3_cmd = run_with_timeout(timeout, string.format("curl --noproxy '*' --http3 -k -w '%%{certs}' -o /dev/null %s 2>/dev/null", q_url)) .. " | " .. awk_first_cert
		local _, h3_pem = exec_call_as_direct(h3_cmd)
		pem = trim(h3_pem or "")
	end
	if not pem:find("BEGIN CERTIFICATE", 1, true) then
		-- Fallback to TCP TLS handshake (covers standard OpenWrt libcurl-mbedtls/wolfssl without --http3 when port shares Caddy/Nginx TLS cert)
		local tcp_to = http3 and math.min(timeout, 6) or timeout
		local tcp_cmd = run_with_timeout(tcp_to, string.format("openssl s_client -connect %s -servername %s -showcerts </dev/null 2>/dev/null", q_connect, q_sni)) .. " | " .. awk_first_cert
		local _, tcp_pem = exec_call_as_direct(tcp_cmd)
		pem = trim(tcp_pem or "")
	end
	if not pem:find("BEGIN CERTIFICATE", 1, true) then
		return nil
	end
	fs.mkdirr("/tmp/etc/kwall_tmp")
	local pem_f = "/tmp/etc/kwall_tmp/cert_" .. gen_random_char(6) .. ".pem"
	fs.writefile(pem_f, pem .. "\n")
	local q_pem = util.shellquote(pem_f)
	local sha_hex = trim(sys.exec("openssl x509 -in " .. q_pem .. " -outform der 2>/dev/null | sha256sum 2>/dev/null | awk '{print $1}'") or ""):upper()
	if sha_hex:lower():find("^e3b0c44298fc1c149afbf4c8996fb924") then sha_hex = "" end
	local spki_b64 = trim(sys.exec("openssl x509 -in " .. q_pem .. " -pubkey -noout 2>/dev/null | openssl pkey -pubin -outform der 2>/dev/null | openssl dgst -sha256 -binary 2>/dev/null | openssl base64 -A 2>/dev/null") or "")
	local subj = trim(sys.exec("openssl x509 -in " .. q_pem .. " -noout -subject -nameopt RFC2253 2>/dev/null") or "")
	local cn = subj:match("CN=([^,/]+)") or ""
	if cn == "" then
		local subj2 = trim(sys.exec("openssl x509 -in " .. q_pem .. " -noout -subject 2>/dev/null") or "")
		cn = subj2:match("CN%s*=%s*([^,/\r\n]+)") or ""
	end
	cn = trim(cn)
	local san_raw = sys.exec("openssl x509 -in " .. q_pem .. " -noout -ext subjectAltName 2>/dev/null") or ""
	local sans = {}
	for d in san_raw:gmatch("DNS:([^,%s\r\n]+)") do
		d = trim(d)
		if d ~= "" then sans[#sans + 1] = d end
	end
	pcall(fs.remove, pem_f)
	local best_domain = cn
	if (best_domain == "" or datatypes.ipaddr(best_domain)) and #sans > 0 then
		best_domain = sans[1]
	end
	if best_domain ~= "" and best_domain:sub(1, 2) == "*." then
		-- Preserve exact SAN/CN or non-wildcard SAN if available
		for _, d in ipairs(sans) do
			if d:sub(1, 2) ~= "*." then best_domain = d; break end
		end
	end
	if sha_hex == "" and spki_b64 == "" and best_domain == "" then
		return nil
	end
	return {
		cert_sha256 = sha_hex,
		spki_sha256 = spki_b64,
		cn = best_domain,
		raw_cn = cn,
		sans = sans,
	}
end

function fetch_cert_sha256(host, port, sni, timeout, http3)
	host = trim(tostring(host or ""))
	if host == "" then return "" end
	port = tonumber(port) or 443
	local raw_host = get_ipv6_only(host)
	if raw_host == "" then raw_host = host end
	sni = trim(tostring(sni or ""))
	if sni == "" then sni = raw_host end
	timeout = tonumber(timeout) or 5
	local info = fetch_cert_details(host, port, sni, timeout, http3)
	if info and type(info.cert_sha256) == "string" and info.cert_sha256 ~= "" then
		return info.cert_sha256:upper()
	end
	return ""
end

function sha256_to_base64(str)
	local decoded = base64Decode(str)
	if decoded ~= str and #decoded == 32 then return base64Encode(decoded) end
	local hex = str:gsub(":", "")
	if #hex ~= 64 or not hex:match("^[A-Fa-f0-9]+$") then return str end
	local binary = hex:gsub("%x%x", function(byte)
		return string.char(tonumber(byte, 16))
	end)
	return base64Encode(binary)
end

function sha256_to_hex(str)
	local binary = base64Decode(str)
	if binary == str or #binary ~= 32 then return str end
	return (binary:gsub(".", function(byte)
		return string.format("%02X", string.byte(byte))
	end))
end

function vps_domain_exclude(domain)
	domain = trim(domain)
	if domain == "" then return true end
	local map = {
		["engage.cloudflareclient.com"] = 1, ["cloudflareclient.com"] = 1, ["google.com"] = 1, ["youtube.com"] = 1,
		["github.com"] = 1, ["telegram.org"] = 1, ["cloudflare.com"] = 1,
		["bing.com"] = 1, ["x.com"] = 1, ["dns.google"] = 1, ["opendns.com"] = 1,
		["cloudflare-dns.com"] = 1, ["one.one.one.one"] = 1, ["quad9.net"] = 1,
		["adguard-dns.com"] = 1, ["nextdns.io"] = 1, ["libredns.gr"] = 1
	}
	while true do
		if map[domain] then return true end
		local p = domain:find("%.")
		if not p then break end
		domain = domain:sub(p + 1)
	end
	return false
end

function get_network_devices()
	local _sysnet = "/sys/class/net/"
	-- Map UCI interface names to their device names and vice versa
	local _iface_to_dev = {}
	local _dev_to_ifaces = {}
	local _iface_proto = {}
	uci:foreach("network", "interface", function(sec)
		local name = sec[".name"]
		if name ~= "loopback" then
			_iface_proto[name] = sec.proto
			if sec.device then
				_iface_to_dev[name] = sec.device
				_dev_to_ifaces[sec.device] = _dev_to_ifaces[sec.device] or {}
				table.insert(_dev_to_ifaces[sec.device], name)
			end
		end
	end)
	-- Classify device type using sysfs attributes
	local function classify_sysfs(dev)
		if fs.stat(_sysnet .. dev .. "/bridge", "type") == "dir" then
			return i18n.translate("Bridge")
		elseif fs.stat(_sysnet .. dev .. "/wireless", "type") == "dir" then
			return i18n.translate("Wireless Adapter")
		elseif dev:match("^tun") or dev:match("^tap") or dev:match("^wg") or dev:match("^ppp") then
			return i18n.translate("Tunnel Interface")
		else
			return i18n.translate("Ethernet Adapter")
		end
	end
	-- Classify offline UCI interfaces by config hints
	local function classify_uci(dev_name, proto)
		if dev_name and dev_name:match("^br%-") then
			return i18n.translate("Bridge")
		elseif proto == "wireguard" or proto == "pppoe" or proto == "pptp" or proto == "l2tp" then
			return i18n.translate("Tunnel Interface")
		else
			return i18n.translate("Interface")
		end
	end

	local _seen = {}
	local _devices = {}
	-- Active kernel devices from /sys/class/net/
	-- Skip bridge member ports (/master) and DSA master devices (/dsa)
	local _iter = fs.dir(_sysnet)
	if _iter then
		for dev in _iter do
			if dev ~= "lo"
				and not dev:match("^veth")
				and not dev:match("^ifb")
				and not dev:match("^gre")
				and not dev:match("^sit")
				and not dev:match("^ip6tnl")
				and not dev:match("^erspan")
				and not fs.stat(_sysnet .. dev .. "/master", "type")
				and not fs.stat(_sysnet .. dev .. "/dsa", "type")
			then
				local dtype = classify_sysfs(dev)
				local label = dtype .. ': "' .. dev .. '"'
				if _dev_to_ifaces[dev] then
					label = label .. " (" .. table.concat(_dev_to_ifaces[dev], ", ") .. ")"
				end
				_devices[#_devices + 1] = { name = dev, label = label, sort = dtype .. ":" .. dev }
				_seen[dev] = true
			end
		end
	end
	-- UCI interfaces whose device does not currently exist
	for iface, dev in pairs(_iface_to_dev) do
		if not _seen[dev] then
			local dtype = classify_uci(dev, _iface_proto[iface])
			local label = dtype .. ': "' .. iface .. '"'
			_devices[#_devices + 1] = { name = iface, label = label, sort = "zzz:" .. iface }
			_seen[dev] = true
		end
	end
	table.sort(_devices, function(a, b) return a.sort < b.sort end)
	return _devices
end


function table_remove_duplicates(t)
	if not t or #t == 0 then return nil end
	local t_lookup = {}
	local new_t = {}
	local x
	for _, x in ipairs(t) do
		if x and #x > 0 then
			if not t_lookup[x] then
				t_lookup[x] = x
				new_t[#new_t+1] = x
			end
		end
	end
	return new_t
end

function gen_wireguard_key()
	if sys.call("command -v wg >/dev/null 2>&1") == 0 then
		local private_key = trim(sys.exec("wg genkey 2>/dev/null") or "")
		local public_key = (private_key ~= "") and trim(sys.exec("printf '%s\n' " .. util.shellquote(private_key) .. " | wg pubkey 2>/dev/null") or "") or ""
		return {
			private_key = private_key,
			public_key = public_key
		}
	end
	local sb = finded_com("sing-box")
	if sb then
		local result = sys.exec(util.shellquote(sb) .. " generate wg-keypair | awk '{print $2}'")
		local s = split(result, "\n")
		local private_key = s[1]
		local public_key = s[2]
		return {
			private_key = private_key,
			public_key = public_key
		}
	end
end

function get_socks_port_by_cache(node_id)
	return get_cache_var("node_%s_socks_port" % { node_id })
end

function set_socks_port_to_cache(node_id, v)
	set_cache_var("node_%s_socks_port" % { node_id }, v)
end

function get_lan_devices()
	local by_mac = {}
	local by_ip = {}
	local list = {}

	local function ipv4_to_num(ip)
		local a, b, c, d = (ip or ""):match("^(%d+)%.(%d+)%.(%d+)%.(%d+)$")
		if not a then return 4294967295 end
		return ((tonumber(a) * 256 + tonumber(b)) * 256 + tonumber(c)) * 256 + tonumber(d)
	end

	local function upsert(mac, ip, name)
		if not mac or mac == "" then return end
		mac = trim(mac):upper()
		if mac == "00:00:00:00:00:00" or not datatypes.macaddr(mac) then return end
		local entry = by_mac[mac]
		if not entry then
			entry = { mac = mac, ip = "", name = "" }
			by_mac[mac] = entry
			by_mac[mac:lower()] = entry
			list[#list + 1] = entry
		end
		if ip and ip ~= "" and datatypes.ip4addr(ip) then
			if entry.ip == "" then
				entry.ip = ip
			end
			by_ip[ip] = entry
		end
		if name and name ~= "" and name ~= "*" and name ~= "-" and not datatypes.ip4addr(name) and not datatypes.ip6addr(name) then
			if entry.name == "" then
				entry.name = name
			end
		end
	end

	pcall(function()
		uci:foreach("dhcp", "host", function(s)
			local hname = s.name or ""
			local hip = s.ip or ""
			local macs = s.mac
			if type(macs) == "table" then
				for _, m in ipairs(macs) do
					for tok in tostring(m):gmatch("[^%s,]+") do
						upsert(tok, hip, hname)
					end
				end
			elseif type(macs) == "string" then
				for tok in macs:gmatch("[^%s,]+") do
					upsert(tok, hip, hname)
				end
			end
		end)
	end)

	local leasefile = "/tmp/dhcp.leases"
	pcall(function()
		local lf = uci:get("dhcp", "@dnsmasq[0]", "leasefile")
		if lf and lf ~= "" then leasefile = lf end
	end)
	if fs.access(leasefile) then
		for line in io.lines(leasefile) do
			local _, mac, ip, host = line:match("^(%S+)%s+(%S+)%s+(%S+)%s+(%S+)")
			if mac then
				upsert(mac, ip, host)
			end
		end
	end

	if fs.access("/proc/net/arp") then
		for line in io.lines("/proc/net/arp") do
			local ip, _, flags, mac = line:match("^(%d+%.%d+%.%d+%.%d+)%s+(%S+)%s+(%S+)%s+(%S+)")
			if ip and mac and flags ~= "0x0" then
				upsert(mac, ip, nil)
			end
		end
	end

	pcall(function()
		sys.net.mac_hints(function(mac, hint)
			if datatypes.ip4addr(hint or "") then
				upsert(mac, hint, nil)
			else
				upsert(mac, nil, hint)
			end
		end)
	end)

	for _, dev in ipairs(list) do
		if dev.name ~= "" and dev.ip ~= "" then
			dev.label = string.format("%s (%s | %s)", dev.name, dev.ip, dev.mac)
		elseif dev.name ~= "" then
			dev.label = string.format("%s (%s)", dev.name, dev.mac)
		elseif dev.ip ~= "" then
			dev.label = string.format("%s (%s)", dev.ip, dev.mac)
		else
			dev.label = dev.mac
		end
	end

	table.sort(list, function(a, b)
		local na, nb = ipv4_to_num(a.ip), ipv4_to_num(b.ip)
		if na ~= nb then return na < nb end
		if (a.name ~= "") ~= (b.name ~= "") then return a.name ~= "" end
		return a.mac < b.mac
	end)

	return list, by_mac, by_ip
end


-- 3-Tier Zero-Friction Reload Engine (Tier 1: Clash API Hot-Switch, Tier 2: Fast Core Reload, Tier 3: Full Firewall Reload)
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
		local tk = (tostring(gn.simple_takeover or "1") ~= "0") and "1" or "0"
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

	for _, rf in ipairs({ "direct_host", "direct_ip", "proxy_host", "proxy_ip", "block_host", "block_ip", "domains_excluded" }) do
		local fp = "/etc/" .. c_config .. "/rules/" .. rf
		local raw = fs.access(fp) and (fs.readfile(fp) or "") or ""
		local digest = md5_string(raw) or tostring(#raw)
		topo_parts[#topo_parts + 1] = "rf:" .. rf .. ":" .. digest
		if rf == "direct_ip" or rf == "proxy_ip" or rf == "block_ip" then
			fw_parts[#fw_parts + 1] = "fw_rf:" .. rf .. ":" .. digest
		end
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
		cargs.filter_https = tostring(cur_uci:get(c_config, "@global[0]", "force_https_soa") or cargs.filter_https or "0")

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
			local nohost = cur_uci:get(c_config, m.vps_id, "override_address") or ""
			local fargs = {}
			if nhost ~= "" then fargs[#fargs + 1] = util.shellquote(nhost) end
			if ndhost ~= "" then fargs[#fargs + 1] = util.shellquote(ndhost) end
			if nohost ~= "" then fargs[#fargs + 1] = util.shellquote(nohost) end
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

	-- Flush Sing-Box in-memory DNS & FakeIP caches so reconnecting flows resolve fresh regional CDN IPs immediately
	pcall(hot_clash_req, api_port, secret, "POST", "/cache/dns/flush")
	pcall(hot_clash_req, api_port, secret, "POST", "/cache/fakeip/flush")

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

try_hot_reload = try_clash_api_hot_reload

-- =============================================================================
-- r30: 6-Class Delay Failure Attribution, /tmp Delay Freshness Cache,
--      Measured Exit Region Writer & Subscription Local-Edit Lock Helpers
-- =============================================================================

local DELAYS_CACHE_MAX = 1000
function get_delays_cache_file()
	return CACHE_PATH .. "/delays_cache.json"
end
local function get_node_loc_detail_file()
	return CACHE_PATH .. "/node_loc_detail.json"
end

function classify_delay_error(err_msg, curl_rc, http_code)
	local m = tostring(err_msg or ""):lower()
	local rc = tonumber(curl_rc) or 0
	local hc = tonumber(http_code) or 0

	local function has(...)
		for i = 1, select("#", ...) do
			local sub = select(i, ...)
			if sub and sub ~= "" and m:find(sub, 1, true) then
				return true
			end
		end
		return false
	end

	if rc == 6 or has("no such host", "lookup ", "server misbehaving", "name resolution", "temporary failure in name") then
		return "dns", i18n.translate("DNS Failed")
	elseif rc == 7 or has("connection refused", "actively refused", "network is unreachable", "no route to host") then
		return "refused", i18n.translate("Refused")
	elseif rc == 35 or rc == 51 or rc == 58 or rc == 60 or has("tls:", "x509", "certificate", "handshake", "bad record mac", "reality") then
		return "tls", i18n.translate("TLS Failed")
	elseif rc == 52 or rc == 56 or has("eof", "connection reset", "broken pipe", "forcibly closed", "early eof", "stream error") then
		return "closed", i18n.translate("Reset / EOF")
	elseif rc == 28 or hc == 504 or has("deadline exceeded", "timeout", "timed out", "i/o timeout") then
		return "timeout", i18n.translate("Timeout")
	elseif hc >= 400 then
		return "http_" .. tostring(hc), "HTTP " .. tostring(hc)
	end
	return "failed", i18n.translate("Unreachable")
end


local function get_detect_cache_file()
	return CACHE_PATH .. "/node_detect.json"
end

function read_detect_cache()
	local f = get_detect_cache_file()
	if not fs.access(f) then
		f = TMP_PATH .. "/node_detect.json"
		if not fs.access(f) then return {} end
	end
	local raw = fs.readfile(f)
	local tbl = (raw and raw ~= "") and jsonc.parse(raw) or nil
	return (type(tbl) == "table") and tbl or {}
end

function record_detect_cache(nid, entry)
	nid = trim(tostring(nid or ""))
	if nid == "" or type(entry) ~= "table" then return end
	fs.mkdirr(CACHE_PATH)
	local tbl = read_detect_cache()
	local now = os.time() or 0
	entry.ts = tonumber(entry.ts) or now
	tbl[nid] = entry

	local keys = {}
	for k, v in pairs(tbl) do
		if type(v) == "table" and (now - (tonumber(v.ts) or 0)) < 86400 then
			keys[#keys + 1] = k
		else
			tbl[k] = nil
		end
	end
	if #keys > 500 then
		table.sort(keys, function(a, b)
			return (tonumber(tbl[a].ts) or 0) > (tonumber(tbl[b].ts) or 0)
		end)
		for i = 501, #keys do
			tbl[keys[i]] = nil
		end
	end

	local tmp_f = get_detect_cache_file() .. ".tmp." .. tostring(nixio.getpid() or "0")
	local encoded = jsonc.stringify(tbl)
	if encoded and fs.writefile(tmp_f, encoded) then
		os.rename(tmp_f, get_detect_cache_file())
	else
		pcall(remove, tmp_f)
	end
end

function preserve_when_hidden(opt, controller_opt, expected_val)
	if type(opt) ~= "table" or type(opt.parse) ~= "function" then return opt end
	local orig_parse = opt.parse
	opt.parse = function(self, section, novld)
		local cur = self.map:formvalue("cbid." .. self.map.config .. "." .. section .. "." .. controller_opt)
		if cur == nil then
			cur = self.map:get(section, controller_opt)
		end
		if expected_val == true then
			if tostring(cur or "") ~= "1" and cur ~= true then return end
		elseif type(expected_val) == "table" then
			local hit = false
			for _, ev in ipairs(expected_val) do
				if tostring(cur or "") == tostring(ev) then hit = true; break end
			end
			if not hit then return end
		else
			if tostring(cur or "") ~= tostring(expected_val) then return end
		end
		return orig_parse(self, section, novld)
	end
	return opt
end

function get_lan_candidate_interfaces()
	local out, seen = {}, {}
	local function is_excluded_iface(dev, sec_name)
		if not dev or dev == "" then return true end
		local d = dev:lower()
		local s = tostring(sec_name or ""):lower()
		if d == "lo" or s == "loopback" or s:find("^wan") or s:find("^modem") then return true end
		if d:find("^pppoe") or d:find("^tun") or d:find("^tap") or d:find("^kwl")
			or d:find("^utun") or d:find("^tailscale") or d:find("^zt")
			or d:find("^docker") or d:find("^veth") or d:find("^ifb")
			or d:find("^ip6") or d:find("^sit") or d:find("^gre") then
			return true
		end
		return false
	end
	local function add_iface(dev, sec_name, ip4)
		dev = trim(tostring(dev or ""))
		if dev == "" or seen[dev] or is_excluded_iface(dev, sec_name) then return end
		if not dev:match("^[A-Za-z0-9_.:@-]+$") then return end
		seen[dev] = true
		local lbl = dev
		if sec_name and sec_name ~= "" and sec_name:lower() ~= dev:lower() then
			lbl = dev .. " (" .. sec_name:upper() .. ")"
		end
		if ip4 and ip4 ~= "" then
			lbl = lbl .. " · " .. ip4
		end
		out[#out + 1] = { name = dev, label = lbl, net = sec_name or "", ip = ip4 or "" }
	end

	local ok_u, net_cur = pcall(function() return require("luci.model.uci").cursor() end)
	if ok_u and net_cur then
		pcall(function()
			net_cur:foreach("network", "interface", function(s)
				local sname = s[".name"] or ""
				local proto = tostring(s.proto or "")
				if proto == "pppoe" or proto == "dhcp" or proto == "dhcpv6" or sname:lower():find("^wan") then
					return
				end
				local dev = s.device or s.ifname or ""
				if type(dev) == "table" then dev = dev[1] or "" end
				dev = trim(tostring(dev):match("^(%S+)") or "")
				if dev == "" and sname == "lan" then dev = "br-lan" end
				local ip4 = s.ipaddr
				if type(ip4) == "table" then ip4 = ip4[1] or "" end
				ip4 = tostring(ip4 or ""):match("^([^/%s]+)") or ""
				if dev ~= "" then add_iface(dev, sname, ip4) end
			end)
		end)
	end
	if fs.access("/sys/class/net") then
		for d in fs.dir("/sys/class/net") do
			if d and (d:find("^br%-") or d == "eth0" or d:find("^lan")) then
				add_iface(d, "", "")
			end
		end
	end
	if #out == 0 then
		out[#out + 1] = { name = "br-lan", label = "br-lan (LAN)", net = "lan", ip = "" }
	end
	return out
end

local PRIVATE_DOMAIN_SUFFIXES = {
	"lan", "local", "localdomain", "internal", "localhost", "home.arpa", "ts.net", "test", "invalid", "example"
}

function is_private_or_overlay_host(host)
	local h = trim(tostring(host or "")):lower():gsub("^%[", ""):gsub("%]$", ""):gsub("%.$", "")
	if h == "" then return true end
	if h == "localhost" or h == "::1" then return true end
	local a, b = h:match("^(%d+)%.(%d+)%.%d+%.%d+$")
	if a and b then
		a, b = tonumber(a), tonumber(b)
		if a == 10 or a == 127 or a == 0 then return true end
		if a == 192 and b == 168 then return true end
		if a == 172 and b >= 16 and b <= 31 then return true end
		if a == 169 and b == 254 then return true end
		if a == 100 and b >= 64 and b <= 127 then return true end -- RFC6598 Tailscale / Carrier NAT
		return false
	end
	if h:find(":", 1, true) then
		local p2 = h:sub(1, 2)
		local p4 = h:sub(1, 4)
		if p2 == "fc" or p2 == "fd" or p4 == "fe80" then return true end
		return false
	end
	if not h:find(".", 1, true) then return true end
	for _, sfx in ipairs(PRIVATE_DOMAIN_SUFFIXES) do
		if h == sfx or h:sub(-(#sfx + 1)) == ("." .. sfx) then
			return true
		end
	end
	return false
end

local _cached_sb_ge_115 = nil
function is_singbox_ge_1_15()
	if _cached_sb_ge_115 ~= nil then return _cached_sb_ge_115 end
	local vok, lver = check_singbox_version()
	_cached_sb_ge_115 = (vok and lver and compare_versions(lver, ">=", "1.15.0")) and true or false
	return _cached_sb_ge_115
end

function audit_node_security(node)
	if type(node) ~= "table" then return nil end
	local proto = tostring(node.protocol or ""):lower()
	if proto:sub(1, 1) == "_" or proto == "custom_json" or proto == "warp" or proto == "masque" or proto == "wireguard" or proto == "ssh" then
		return nil
	end
	local conflict = nil
	if proto == "vless" and tostring(node.flow or ""):lower():find("^xtls") and tostring(node.mux or "0") == "1" then
		conflict = "vision_mux"
	end
	local addr = trim(tostring(node.address or ""))
	local risk = nil
	if addr ~= "" and not is_private_or_overlay_host(addr) then
		local has_tls = (tostring(node.tls or "0") == "1") or (tostring(node.reality or "0") == "1")
			or proto == "hysteria2" or proto == "tuic" or proto == "naive" or proto == "anytls"
		if not has_tls then
			if proto == "trojan" or proto == "http" or proto == "socks" then
				risk = "plaintext"
			elseif proto == "vless" then
				local enc = trim(tostring(node.encryption or "none")):lower()
				if enc == "" or enc == "none" then
					risk = "plaintext"
				end
			end
		elseif tostring(node.reality or "0") ~= "1" and tostring(node.tls_allowInsecure or "0") == "1" then
			local has_pubkey_pin = (trim(tostring(node.tls_pubkeySHA256 or "")) ~= "")
			local has_cert_pin = is_singbox_ge_1_15() and (trim(tostring(node.tls_pinSHA256 or "")) ~= "")
			if not (has_pubkey_pin or has_cert_pin) then
				risk = "insecure_tls"
			end
		end
	end
	if not conflict and not risk then return nil end
	return { conflict = conflict, risk = risk }
end

local SHARE_URI_SCHEMES = {
	"vless", "vmess", "trojan", "ss", "ssr", "hy2", "hysteria2",
	"tuic", "anytls", "warp", "wireguard", "wg", "masque",
	"naive%+https", "naive%+quic", "socks5", "socks", "ssh",
	"clash", "sing%-box", "v2rayng", "hiddify", "sub"
}

local DUMMY_DOC_HOSTS = {
	["example.com"] = true, ["www.example.com"] = true, ["example.org"] = true,
	["example.net"] = true, ["your-domain.com"] = true, ["yourdomain.com"] = true,
	["server"] = true, ["server.com"] = true, ["host"] = true,
	["127.0.0.1"] = true, ["0.0.0.0"] = true, ["localhost"] = true,
}

function extract_importable_links_from_messy_text(raw_text)
	local s = trim(tostring(raw_text or ""))
	if s == "" then return nil end
	-- Skip pure JSON, Clash YAML (proxies / proxy-providers), or Surge / Surfboard .conf
	local first_ch = s:sub(1, 1)
	if first_ch == "{" or first_ch == "["
		or s:find("^proxies:%s*[\r\n]") or s:find("\nproxies:%s*[\r\n]")
		or s:find("^proxy%-providers:%s*[\r\n]") or s:find("\nproxy%-providers:%s*[\r\n]")
		or s:find("^%[Proxy%]%s*[\r\n]") or s:find("\n%[Proxy%]%s*[\r\n]") then
		return nil
	end
	-- Decode common HTML entities when pasted from web pages / Telegram HTML
	local cleaned = s
		:gsub("&amp;", "&")
		:gsub("&#38;", "&")
		:gsub("&quot;", '"')
		:gsub("&#39;", "'")
		:gsub("&lt;", "<")
		:gsub("&gt;", ">")
		:gsub("<br%s*/?>", "\n")
		:gsub("</p>", "\n")
		:gsub("</div>", "\n")
		:gsub("</li>", "\n")
		:gsub("</code>", "\n")
		:gsub("`", "\n")

	local all_hits = {}
	local real_hits = {}
	local seen = {}

	local function push_candidate(u)
		u = trim(tostring(u or "")):gsub("[\"'<>%(%)%[%]，。；！）]+$", "")
		if u == "" or seen[u] then return end
		seen[u] = true
		local host = u:match("^[%w%+%-%.]+://[^/@]*@([^/:%?#]+)") or u:match("^[%w%+%-%.]+://([^/:%?#]+)")
		host = host and host:lower() or ""
		all_hits[#all_hits + 1] = u
		if not DUMMY_DOC_HOSTS[host] then
			real_hits[#real_hits + 1] = u
		end
	end

	-- Scan token by token across whitespace/quotes/angle-brackets
	for tok in cleaned:gmatch("[^%s\"'<>]+") do
		local low = tok:lower()
		local best_idx = nil
		for _, sch in ipairs(SHARE_URI_SCHEMES) do
			local s_idx = low:find(sch .. "://")
			if s_idx and (s_idx == 1 or not low:sub(s_idx - 1, s_idx - 1):match("[%w%+%-%.]")) then
				if not best_idx or s_idx < best_idx then
					best_idx = s_idx
				end
			end
		end
		local matched_scheme = false
		if best_idx then
			push_candidate(tok:sub(best_idx))
			matched_scheme = true
		end
		if not matched_scheme then
			local h_idx = low:find("https?://")
			if h_idx then
				local u = tok:sub(h_idx)
				local ul = u:lower()
				if ul:find("sub") or ul:find("token=") or ul:find("clash") or ul:find("sing%-box") or ul:find("api/v1/client") or ul:find("%.yaml") or ul:find("%.yml") or ul:find("%.txt") then
					push_candidate(u)
				end
			end
		end
	end

	local chosen = (#real_hits > 0) and real_hits or all_hits
	if #chosen == 0 then return nil end
	return chosen
end

local function get_udp_cache_file()
	return CACHE_PATH .. "/udp_test.json"
end

function read_udp_cache()
	local f = get_udp_cache_file()
	if not fs.access(f) then
		f = TMP_PATH .. "/udp_test.json"
		if not fs.access(f) then return {} end
	end
	local raw = fs.readfile(f)
	local tbl = (raw and raw ~= "") and jsonc.parse(raw) or nil
	return (type(tbl) == "table") and tbl or {}
end

function record_udp_cache(nid, entry)
	nid = trim(tostring(nid or ""))
	if nid == "" or type(entry) ~= "table" then return end
	fs.mkdirr(CACHE_PATH)
	local tbl = read_udp_cache()
	entry.ts = tonumber(entry.ts) or os.time() or 0
	tbl[nid] = entry
	local tmp_f = get_udp_cache_file() .. ".tmp." .. tostring(nixio.getpid() or "0")
	local encoded = jsonc.stringify(tbl)
	if encoded and fs.writefile(tmp_f, encoded) then
		os.rename(tmp_f, get_udp_cache_file())
	else
		pcall(remove, tmp_f)
	end
end

-- Single-process multi-port Sing-Box test harness with `sing-box check` bisect bad-node isolation
function run_batch_singbox_harness(node_ids, worker_fn, opts)
	opts = opts or {}
	if type(node_ids) ~= "table" or #node_ids == 0 then return {} end
	local sb_bin = finded_com("sing-box")
	if not sb_bin or sb_bin == "" then
		return {}, "missing_singbox"
	end
	local util_sb = require "luci.kwall.util_sing-box"
	local results = {}
	local direct_socks_items = {}
	local sb_candidates = {}

	for idx, raw_id in ipairs(node_ids) do
		local nid = trim(tostring(raw_id or ""))
		if nid ~= "" then
			local nsec = uci_get_c(nid)
			if not nsec then
				results[nid] = { ok = false, code = "not_found", label = i18n.translate("Error") }
			elseif nsec[".type"] == "socks" then
				local p = tonumber(nsec.port)
				if nsec.enabled == "1" and p and p > 0 then
					direct_socks_items[#direct_socks_items + 1] = { id = nid, host = "127.0.0.1", port = p }
				else
					results[nid] = { ok = false, code = "disabled", label = i18n.translate("Disabled") }
				end
			elseif nsec.type == "Socks" and (not nsec.chain_proxy or nsec.chain_proxy == "") then
				local p = tonumber(nsec.port)
				local a = trim(tostring(nsec.address or ""))
				if a ~= "" and p and p > 0 and not nsec.username and not nsec.password then
					direct_socks_items[#direct_socks_items + 1] = { id = nid, host = a, port = p }
				else
					nsec = clone(nsec)
					nsec.type = "sing-box"
					nsec.protocol = "socks"
					sb_candidates[#sb_candidates + 1] = { id = nid, sec = nsec, idx = idx }
				end
			elseif nsec.protocol == "_shunt" then
				results[nid] = { ok = false, code = "skip", label = "---" }
			else
				sb_candidates[#sb_candidates + 1] = { id = nid, sec = clone(nsec), idx = idx }
			end
		end
	end

	-- Build per-candidate self-contained outbound list (including any 1-hop preproxy/landing chain)
	local prepared = {}
	for _, cand in ipairs(sb_candidates) do
		local nid = cand.id
		local sec = cand.sec
		local cyc = has_node_cycle(nid)
		if cyc then
			results[nid] = { ok = false, code = "cycle_err", label = i18n.translate("Cycle Error") }
		else
			local ok_ob, ob_list_or_err, main_tag, endpoints_list = pcall(function()
				local list = {}
				local eps = {}
				local tag_main = "btest-ob-" .. nid
				if sec.protocol == "_iface" and sec.iface then
					list[#list + 1] = { type = "direct", tag = tag_main, bind_interface = sec.iface, routing_mark = 255 }
					return list, tag_main, eps
				elseif sec.protocol == "_urltest" then
					local children = (sec.node_add_mode == "batch") and get_batch_nodes(sec) or sec.urltest_node
					if type(children) == "string" then
						local t = {}; for w in children:gmatch("%S+") do t[#t + 1] = w end; children = t
					end
					local ctags = {}
					for _, cid in ipairs(children or {}) do
						local csec = uci_get_c(cid)
						if csec and not tostring(csec.protocol or ""):find("^_") then
							local ctag = "btest-ut-" .. nid .. "-" .. cid
							local cob = util_sb.gen_outbound("btest", clone(csec), ctag, { raw_tag = true }, true)
							if cob then
								for k in pairs(cob) do if type(k) == "string" and k:sub(1, 1) == "_" then cob[k] = nil end end
								if cob.type == "wireguard" or cob.type == "warp" then
									local ex = util_sb.extract_endpoints and util_sb.extract_endpoints({ cob }, {}) or nil
									if ex and ex[1] then eps[#eps + 1] = ex[1] else list[#list + 1] = cob end
								else
									list[#list + 1] = cob
								end
								ctags[#ctags + 1] = ctag
							end
						end
					end
					if #ctags == 0 then error("empty_urltest") end
					list[#list + 1] = { type = "urltest", tag = tag_main, outbounds = ctags, url = get_probe_url(), interval = "3m" }
					return list, tag_main, eps
				end

				local hop_tag = nil
				if tostring(sec.chain_proxy or "") == "1" and sec.preproxy_node then
					local psec = uci_get_c(sec.preproxy_node)
					if psec and not tostring(psec.protocol or ""):find("^_") then
						hop_tag = "btest-pre-" .. nid
						local pob = util_sb.gen_outbound("btest", clone(psec), hop_tag, { raw_tag = true }, true)
						if pob then
							for k in pairs(pob) do if type(k) == "string" and k:sub(1, 1) == "_" then pob[k] = nil end end
							if not pob.detour and not pob.bind_interface and pob.server then pob.detour = "direct" end
							list[#list + 1] = pob
						else
							hop_tag = nil
						end
					end
				end

				local sec_clean = clone(sec)
				local bind_if = (tostring(sec_clean.chain_proxy or "") == "3") and sec_clean.outbound_iface or nil
				sec_clean.chain_proxy = nil
				local ob = util_sb.gen_outbound("btest", sec_clean, tag_main, { raw_tag = true }, true)
				if not ob then error("nil_outbound") end
				for k in pairs(ob) do if type(k) == "string" and k:sub(1, 1) == "_" then ob[k] = nil end end
				if bind_if and bind_if ~= "" then
					ob.detour = nil
					ob.bind_interface = bind_if
				elseif hop_tag then
					ob.detour = hop_tag
				elseif not ob.detour and not ob.bind_interface and (ob.server or ob.type == "masque" or ob.type == "warp") then
					ob.detour = "direct"
				end
				if ob.server and not datatypes.hostname(ob.server) then
					ob.domain_resolver = nil
				end
				if ob.type == "wireguard" or ob.type == "warp" then
					local ex = util_sb.extract_endpoints and util_sb.extract_endpoints({ ob }, {}) or nil
					if ex and ex[1] then eps[#eps + 1] = ex[1] else list[#list + 1] = ob end
				else
					list[#list + 1] = ob
				end
				return list, tag_main, eps
			end)
			if ok_ob and type(ob_list_or_err) == "table" and main_tag then
				prepared[#prepared + 1] = {
					id = nid,
					outbounds = ob_list_or_err,
					endpoints = endpoints_list or {},
					main_tag = main_tag,
				}
			else
				results[nid] = { ok = false, code = "cfg_err", label = i18n.translate("Config Error"), raw = tostring(ob_list_or_err or "") }
			end
		end
	end

	local work_dir = "/tmp/kwl_btest_" .. tostring(nixio.getpid() or "0") .. "_" .. gen_random_char(5)
	fs.mkdirr(work_dir)

	local function build_cfg_for_slice(slice)
		local inbounds = {}
		local outbounds = {
			{ type = "direct", tag = "direct", routing_mark = 255 }
		}
		local endpoints = {}
		local rules = {}
		for i, item in ipairs(slice) do
			local in_tag = "btest-in-" .. tostring(i)
			inbounds[#inbounds + 1] = {
				type = "mixed",
				tag = in_tag,
				listen = "127.0.0.1",
				listen_port = item.port,
			}
			for _, ob in ipairs(item.outbounds) do outbounds[#outbounds + 1] = ob end
			for _, ep in ipairs(item.endpoints) do endpoints[#endpoints + 1] = ep end
			rules[#rules + 1] = { action = "route", inbound = { in_tag }, outbound = item.main_tag }
		end
		local cfg = {
			log = { disabled = true },
			dns = {
				servers = { { type = "local", tag = "direct", prefer_go = true } },
			},
			inbounds = inbounds,
			outbounds = outbounds,
			endpoints = (#endpoints > 0) and endpoints or nil,
			route = {
				rules = rules,
				final = "direct",
				default_domain_resolver = { server = "direct" },
			},
		}
		return jsonc.stringify(cfg)
	end

	-- Allocate distinct local ephemeral ports for prepared items
	local base_port = 49100 + ((tonumber(nixio.getpid()) or 0) % 600) * 2
	local used_ports = {}
	for _, item in ipairs(prepared) do
		local p = get_new_port(base_port)
		while used_ports[p] do
			p = get_new_port(p + 1)
		end
		used_ports[p] = true
		base_port = p + 1
		item.port = p
		item.host = "127.0.0.1"
	end

	-- Validate batch config via `sing-box check`; recursively bisect if 1 bad node breaks check
	local function filter_valid_slice(slice)
		if #slice == 0 then return {} end
		local chk_f = work_dir .. "/chk.json"
		fs.writefile(chk_f, build_cfg_for_slice(slice) or "{}")
		local rc = sys.call(util.shellquote(sb_bin) .. " check --disable-color -c " .. util.shellquote(chk_f) .. " >/dev/null 2>&1")
		if rc == 0 then
			return slice
		end
		if #slice == 1 then
			results[slice[1].id] = { ok = false, code = "cfg_err", label = i18n.translate("Config Error") }
			return {}
		end
		local mid = math.floor(#slice / 2)
		local left, right = {}, {}
		for i = 1, mid do left[#left + 1] = slice[i] end
		for i = mid + 1, #slice do right[#right + 1] = slice[i] end
		local v_left = filter_valid_slice(left)
		local v_right = filter_valid_slice(right)
		local merged = {}
		for _, x in ipairs(v_left) do merged[#merged + 1] = x end
		for _, x in ipairs(v_right) do merged[#merged + 1] = x end
		return merged
	end

	local valid_sb_items = filter_valid_slice(prepared)
	local sb_pid = nil

	local ok_exec, exec_err = pcall(function()
		if #valid_sb_items > 0 then
			-- Ensure anti-loop direct_node_list includes tested node IDs once per batch
			fs.mkdirr(TMP_PATH)
			local dnl_path = TMP_PATH .. "/direct_node_list"
			local dnl_f = io.open(dnl_path, "a")
			if dnl_f then
				for _, it in ipairs(valid_sb_items) do
					dnl_f:write(tostring(it.id) .. "\n")
				end
				dnl_f:close()
				if get_cache_var("NFT_READY") == "1" then
					sys.call("/usr/share/kwall/nftables.sh filter_direct_node_list >/dev/null 2>&1")
				end
			end

			local run_f = work_dir .. "/run.json"
			local pid_f = work_dir .. "/sb.pid"
			fs.writefile(run_f, build_cfg_for_slice(valid_sb_items) or "{}")
			sys.call(string.format(
				"(%s run --disable-color -c %s >/dev/null 2>&1 & echo $! > %s)",
				util.shellquote(sb_bin),
				util.shellquote(run_f),
				util.shellquote(pid_f)
			))
			sb_pid = tonumber(trim(fs.readfile(pid_f) or ""))

			-- Wait up to 1.2s for first port to accept TCP (abort immediately if sing-box exited)
			local first_p = valid_sb_items[1].port
			local sb_ready = false
			for _ = 1, 24 do
				if sb_pid and nixio.kill and not nixio.kill(sb_pid, 0) then
					break
				end
				local s = nixio.socket("inet", "stream")
				if s then
					s:setopt("socket", "rcvtimeo", 1)
					s:setopt("socket", "sndtimeo", 1)
					local ok_c = s:connect("127.0.0.1", first_p)
					s:close()
					if ok_c then
						sb_ready = true
						break
					end
				end
				if nixio.nanosleep then nixio.nanosleep(0, 50000000) else sys.call("sleep 0.05 2>/dev/null || sleep 1") end
			end
			if not sb_ready then
				for _, it in ipairs(valid_sb_items) do
					results[it.id] = { ok = false, code = "cfg_err", label = i18n.translate("Config Error") }
				end
				valid_sb_items = {}
			end
		end

		local all_ready = {}
		for _, it in ipairs(direct_socks_items) do all_ready[#all_ready + 1] = it end
		for _, it in ipairs(valid_sb_items) do all_ready[#all_ready + 1] = it end
		if #all_ready > 0 then
			worker_fn(all_ready, results, work_dir)
		end
	end)

	if sb_pid and sb_pid > 1 then
		sys.call("kill -9 " .. tostring(sb_pid) .. " >/dev/null 2>&1")
	end
	pcall(remove, work_dir)
	if not ok_exec then
		return results, tostring(exec_err)
	end
	return results, nil
end

-- Try Clash API unified delay for nodes already loaded in live global Sing-Box
local function try_batch_live_clash_delays(node_ids)
	if get_cache_var("ENABLED_DEFAULT_ACL") ~= "1" then return {}, node_ids end
	local api_port = tonumber(get_cache_var("CLASH_API_PORT") or "")
	if not api_port or api_port <= 0 then return {}, node_ids end
	local secret_file = TMP_PATH .. "/clash_api.secret"
	local secret = fs.access(secret_file) and trim(fs.readfile(secret_file) or "") or ""
	-- Quick probe /proxies once
	local hdr = (secret ~= "") and ("-H " .. util.shellquote("Authorization: Bearer " .. secret) .. " ") or ""
	local raw = sys.exec(string.format("curl --noproxy '*' -s -m 1 %s'http://127.0.0.1:%d/proxies' 2>/dev/null", hdr, api_port)) or ""
	local parsed = (raw ~= "") and jsonc.parse(raw) or nil
	local pmap = (parsed and type(parsed.proxies) == "table") and parsed.proxies or nil
	if not pmap then return {}, node_ids end

	local tag_by_nid = {}
	for ptag, pobj in pairs(pmap) do
		if type(ptag) == "string" and type(pobj) == "table" then
			for _, nid in ipairs(node_ids) do
				if not tag_by_nid[nid] then
					if ptag == ("spl-" .. nid) or ptag == ("kwl-fo-" .. nid) or ptag == ("kwl-live-" .. nid) or ptag == ("ut-" .. nid) or ptag:find("^" .. nid:gsub("([^%w])", "%%%1") .. ":") then
						tag_by_nid[nid] = ptag
					end
				end
			end
		end
	end

	local hit_ids, rem_ids = {}, {}
	for _, nid in ipairs(node_ids) do
		if tag_by_nid[nid] then hit_ids[#hit_ids + 1] = nid else rem_ids[#rem_ids + 1] = nid end
	end
	if #hit_ids == 0 then return {}, node_ids end

	local probe_u = UrlEncode(get_probe_url())
	local tmp_d = "/tmp/kwl_clash_bd_" .. gen_random_char(5)
	fs.mkdirr(tmp_d)
	local cmds = {}
	for i, nid in ipairs(hit_ids) do
		local enc_tag = UrlEncode(tag_by_nid[nid])
		local out_f = tmp_d .. "/" .. tostring(i) .. ".json"
		cmds[#cmds + 1] = string.format(
			"curl --noproxy '*' -s -m 4 %s'http://127.0.0.1:%s/proxies/%s/delay?timeout=3200&url=%s' > %s 2>/dev/null &",
			hdr, api_port, enc_tag, probe_u, util.shellquote(out_f)
		)
	end
	cmds[#cmds + 1] = "wait"
	sys.call(table.concat(cmds, " "))

	local live_results = {}
	local retry_in_harness = {}
	local now_ts = os.time() or 0
	for i, nid in ipairs(hit_ids) do
		local out_f = tmp_d .. "/" .. tostring(i) .. ".json"
		local body = fs.access(out_f) and fs.readfile(out_f) or ""
		local jr = (body ~= "") and jsonc.parse(body) or nil
		local dval = jr and tonumber(jr.delay)
		if dval and dval > 0 then
			live_results[nid] = {
				ok = true,
				http_code = 204,
				ms = math.max(1, math.floor(dval + 0.5)),
				use_time = string.format("%.2f", dval),
				unified_delay = true,
				tested_at = now_ts,
			}
		else
			-- Retest via half-concurrency or harness fallback
			retry_in_harness[#retry_in_harness + 1] = nid
		end
	end
	pcall(remove, tmp_d)
	for _, nid in ipairs(rem_ids) do retry_in_harness[#retry_in_harness + 1] = nid end
	return live_results, retry_in_harness
end

function run_batch_urltest(node_ids, opts)
	opts = opts or {}
	local clean_ids = {}
	local seen = {}
	for _, id in ipairs(node_ids or {}) do
		local nid = trim(tostring(id or ""))
		if nid ~= "" and not seen[nid] then
			seen[nid] = true
			clean_ids[#clean_ids + 1] = nid
		end
	end
	if #clean_ids == 0 then return {} end

	local all_results, remaining = try_batch_live_clash_delays(clean_ids)
	local min_mem_kb = tonumber(opts.min_mem_avail_kb)
	if #remaining > 0 and min_mem_kb and min_mem_kb > 0 then
		local avail_kb = get_mem_available_kb()
		if avail_kb and avail_kb < min_mem_kb then
			opts._skipped_low_mem_kb = avail_kb
			for _, nid in ipairs(remaining) do
				all_results[nid] = { ok = false, code = "skip", skip_reason = "low_mem" }
			end
			remaining = {}
		end
	end
	local probe_url = get_probe_url()
	local chunk_size = math.min(20, math.max(4, tonumber(opts.chunk_size) or 18))
	local r1_timeout = math.min(8, math.max(1, tonumber(opts.round1_timeout) or 3))
	local now_ts = os.time() or 0

	local function run_curl_round(items, work_dir, max_parallel, timeout_sec)
		local round_out = {}
		local idx = 1
		while idx <= #items do
			local cmds = {}
			local upper = math.min(#items, idx + max_parallel - 1)
			for j = idx, upper do
				local it = items[j]
				local rf = work_dir .. "/r_" .. it.id .. ".txt"
				local px = string.format("socks5h://%s:%d", it.host or "127.0.0.1", tonumber(it.port))
				cmds[#cmds + 1] = string.format(
					"( /usr/bin/curl -ksI -o /dev/null -x %s --connect-timeout %d --max-time %d -w '%%{http_code}:%%{time_pretransfer}:%%{time_starttransfer}' %s > %s 2>/dev/null; printf ':%%s' $? >> %s ) &",
					util.shellquote(px),
					timeout_sec,
					timeout_sec + 1,
					util.shellquote(probe_url),
					util.shellquote(rf),
					util.shellquote(rf)
				)
			end
			cmds[#cmds + 1] = "wait"
			sys.call(table.concat(cmds, " "))
			for j = idx, upper do
				local it = items[j]
				local rf = work_dir .. "/r_" .. it.id .. ".txt"
				local raw = fs.access(rf) and (fs.readfile(rf) or "") or ""
				pcall(remove, rf)
				local code, pre, start_t, crc = raw:match("^%s*(%d+):([%d%.]+):([%d%.]+):?(%d*)%s*$")
				code, pre, start_t, crc = tonumber(code), tonumber(pre), tonumber(start_t), tonumber(crc) or 0
				if code and code >= 200 and code < 400 and pre and start_t and start_t > 0 and start_t >= pre then
					local ms_val = math.max(1, math.floor((start_t - pre) * 1000 + 0.5))
					local hs_val = math.floor(pre * 1000 + 0.5)
					round_out[it.id] = {
						ok = true,
						http_code = code,
						ms = ms_val,
						hs_ms = hs_val,
						use_time = tostring(ms_val),
						handshake_time = tostring(hs_val),
						tested_at = now_ts,
					}
				else
					local rcode, rlbl = classify_delay_error("", crc ~= 0 and crc or 28, code)
					round_out[it.id] = {
						ok = false,
						http_code = (code and code > 0) and code or nil,
						error_code = rcode,
						error_label = rlbl,
						error_raw = (crc ~= 0) and ("curl exit " .. tostring(crc)) or "",
						tested_at = now_ts,
					}
				end
			end
			idx = upper + 1
		end
		return round_out
	end

	local c_idx = 1
	while c_idx <= #remaining do
		local slice = {}
		local c_end = math.min(#remaining, c_idx + chunk_size - 1)
		for j = c_idx, c_end do slice[#slice + 1] = remaining[j] end
		local chunk_res = run_batch_singbox_harness(slice, function(ready_items, res_tbl, work_dir)
			-- Round 1: full chunk concurrency
			local r1 = run_curl_round(ready_items, work_dir, math.min(#ready_items, 16), r1_timeout)
			local failed_items = {}
			for _, it in ipairs(ready_items) do
				local hit = r1[it.id]
				if hit and hit.ok then
					res_tbl[it.id] = hit
				else
					failed_items[#failed_items + 1] = it
					res_tbl[it.id] = hit
				end
			end
			-- Round 2 (v2rayN half-concurrency retry): re-probe timed-out nodes at <= 6 concurrency while core is warm
			if #failed_items > 0 and opts.retry_failed ~= false then
				local half_p = math.max(1, math.min(6, math.ceil(#ready_items / 2)))
				local r2 = run_curl_round(failed_items, work_dir, half_p, 4)
				for _, it in ipairs(failed_items) do
					if r2[it.id] and r2[it.id].ok then
						res_tbl[it.id] = r2[it.id]
					end
				end
			end
		end, opts)
		for nid, rec in pairs(chunk_res) do
			all_results[nid] = rec
		end
		c_idx = c_end + 1
	end

	-- Persist all batch results atomically once into delays_cache & sync into Smart Optimal Leaderboard
	fs.mkdirr(CACHE_PATH)
	local cache_tbl = read_delays_cache()
	local smart_updates = {}
	for nid, r in pairs(all_results) do
		if r.ok and r.ms then
			cache_tbl[nid] = {
				ms = r.ms,
				hs_ms = r.hs_ms,
				code = "ok",
				unified = r.unified_delay and true or nil,
				ts = now_ts,
			}
			smart_updates[nid] = { ok = true, ms = r.ms, stage = "http", ts = now_ts }
		elseif r.code ~= "skip" then
			cache_tbl[nid] = {
				code = r.error_code or r.code or "timeout",
				label = r.error_label or r.label or i18n.translate("Timeout"),
				raw = r.error_raw or r.raw or "",
				ts = now_ts,
			}
			smart_updates[nid] = { ok = false, ms = 0, stage = "fail", ts = now_ts }
		end
	end
	local tmp_f = get_delays_cache_file() .. ".tmp." .. tostring(nixio.getpid() or "0")
	local enc = jsonc.stringify(cache_tbl)
	if enc and fs.writefile(tmp_f, enc) then
		os.rename(tmp_f, get_delays_cache_file())
	else
		pcall(remove, tmp_f)
	end
	pcall(sync_delays_to_smart_optimal, smart_updates)

	return all_results
end

function run_batch_udptest(node_ids, opts)
	opts = opts or {}
	local stun = require "luci.kwall.stun_probe"
	local clean_ids = {}
	local seen = {}
	for _, id in ipairs(node_ids or {}) do
		local nid = trim(tostring(id or ""))
		if nid ~= "" and not seen[nid] then
			seen[nid] = true
			clean_ids[#clean_ids + 1] = nid
		end
	end
	if #clean_ids == 0 then return {} end

	local stun_cands = stun.resolve_stun_candidates_fast(nixio)
	local all_results = {}
	local chunk_size = math.min(8, math.max(1, tonumber(opts.chunk_size) or 6))
	local now_ts = os.time() or 0
	local idx = 1
	while idx <= #clean_ids do
		local slice = {}
		local upper = math.min(#clean_ids, idx + chunk_size - 1)
		for j = idx, upper do slice[#slice + 1] = clean_ids[j] end
		local chunk_res = run_batch_singbox_harness(slice, function(ready_items, res_tbl)
			for _, it in ipairs(ready_items) do
				local ures = stun.probe_socks5_udp_fast(it.host or "127.0.0.1", it.port, {
					nixio = nixio,
					candidates = stun_cands,
					timeout_ms = tonumber(opts.timeout_ms) or 1500,
				})
				res_tbl[it.id] = {
					ok = ures.ok and true or false,
					ms = ures.ms,
					mode = ures.mode,
					error = ures.error,
					ts = now_ts,
				}
			end
		end, opts)
		for nid, rec in pairs(chunk_res) do
			all_results[nid] = rec
			record_udp_cache(nid, rec)
		end
		idx = upper + 1
	end
	return all_results
end

-- Post-Subscription Automated Workflow (Top 3: Auto-Test + 3-Circuit-Breaker Clean + Latency Sort)
function run_subscription_post_workflow(sub_entries, is_cron, log_fn, wf_opts)
	if type(sub_entries) ~= "table" or #sub_entries == 0 then return { changed = false } end
	wf_opts = type(wf_opts) == "table" and wf_opts or {}
	local is_qs = wf_opts.quick_start and true or false
	local logger = type(log_fn) == "function" and log_fn or log
	if is_cron and not is_qs and uci_get_c("@global[0]", "enabled") ~= "1" then
		logger("订阅工作流：全局代理当前处于停用状态，计划任务仅更新节点列表，跳过后台真连接测速。")
		return { changed = false, active_changed = false, skipped_reason = "service_disabled" }
	end
	local cur = uci
	local any_changed = false
	local active_changed = false
	local rh_mode = is_returnhome_mode()
	local qs_max_nodes = tonumber(wf_opts.quickstart_max_nodes) or 48
	local min_mem_kb = tonumber(wf_opts.min_mem_avail_kb) or 49152

	-- Collect all protected referenced node IDs across Global, Shunt, Socks, URLTest, and Chain Proxy
	local protected = {}
	local function mark_ref(v)
		if type(v) == "table" then
			for _, x in ipairs(v) do mark_ref(x) end
		elseif type(v) == "string" then
			for tok in v:gmatch("%S+") do
				if tok ~= "" and tok ~= "nil" and tok ~= "default" then protected[tok] = true end
			end
		end
	end
	mark_ref(uci_get_c("@global[0]", "node"))
	mark_ref(uci_get_c("@global[0]", "udp_node"))
	mark_ref(uci_get_c("@global[0]", "failover_backup_nodes"))
	mark_ref(get_cache_var("ACL_GLOBAL_node"))
	mark_ref(get_cache_var("socks_failover"))
	mark_ref(get_cache_var("FAILOVER_MAIN_NODE"))
	if type(read_mode_override) == "function" then
		local mo_p = read_mode_override()
		if mo_p and mo_p.active then
			mark_ref(mo_p.leaf_node)
			mark_ref(mo_p.saved_node)
		end
	end
	uci_foreach_c("socks", function(sk)
		mark_ref(sk.node)
		mark_ref(sk.autoswitch_backup_node)
	end)
	uci_foreach_c("subscribe_list", function(sb)
		mark_ref(sb.preproxy_node)
		mark_ref(sb.to_node)
	end)
	uci_foreach_c("simple_shunt_rule", function(sr)
		mark_ref(sr.node)
		mark_ref(sr.proxy_tag)
		mark_ref(sr.fallback_nodes)
	end)
	uci_foreach_c("lan_acl", function(la) mark_ref(la.node) end)
	uci_foreach_c("nodes", function(nd)
		if nd.is_fav == "1" or (nd.user_edited and nd.user_edited ~= "") then
			protected[nd[".name"]] = true
		end
		if nd.protocol == "_shunt" then
			mark_ref(nd.default_node)
			mark_ref(nd.default_proxy_tag)
			mark_ref(nd.default_fallback_nodes)
			mark_ref(nd.ruleset_download_detour)
			mark_ref(nd.main_node)
		elseif nd.protocol == "_urltest" then
			mark_ref(nd.urltest_node)
		end
		mark_ref(nd.preproxy_node)
		mark_ref(nd.to_node)
	end)

	for _, sub in ipairs(sub_entries) do
		local sid = sub.id
		local rmk = trim(tostring(sub.remark or ""))
		local wf = tonumber(sub.workflow) or 0
		-- Snapshot consistency check: verify subscription still exists with same remark
		local live_sub = sid and uci_get_c(sid) or nil
		if wf >= 1 and rmk ~= "" and live_sub and trim(tostring(live_sub.remark or "")) == rmk then
			local grp_nodes = {}
			uci_foreach_c("nodes", function(nd)
				if trim(tostring(nd.group or "")):lower() == rmk:lower() and has_valid_node_endpoint(nd) then
					grp_nodes[#grp_nodes + 1] = nd
				end
			end)
			if #grp_nodes > 0 and (not is_cron or #grp_nodes <= 120) then
				local cand_entries = {}
				for idx_n, nd in ipairs(grp_nodes) do
					local nrmk = nd.remarks or ""
					if not is_failover_info_node(nrmk) then
						local tier = score_quickstart_affinity(nrmk, rh_mode)
						local hmult = is_high_multiplier_node(nrmk) and 1 or 0
						cand_entries[#cand_entries + 1] = { id = nd[".name"], tier = tier, hmult = hmult, orig = idx_n }
					end
				end
				local total_cands = #cand_entries
				local qs_capped = false
				if is_qs and qs_max_nodes > 0 and total_cands > qs_max_nodes then
					qs_capped = true
					table.sort(cand_entries, function(a, b)
						if a.hmult ~= b.hmult then return a.hmult < b.hmult end
						if a.tier ~= b.tier then return a.tier < b.tier end
						return a.orig < b.orig
					end)
				end
				local test_ids = {}
				local tested_set = {}
				local limit_cnt = qs_capped and qs_max_nodes or total_cands
				for i = 1, limit_cnt do
					local nid = cand_entries[i].id
					test_ids[#test_ids + 1] = nid
					tested_set[nid] = true
				end
				if #test_ids > 0 then
					if qs_capped then
						logger(string.format("订阅工作流【%s】：快速导入共 %d 个节点，优先并发真测速前 %d 个高优先级节点以加速起网...", rmk, total_cands, #test_ids))
					else
						logger(string.format("订阅工作流【%s】：正在批量真连接测速 %d 个节点...", rmk, #test_ids))
					end
					local ut_opts = {
						chunk_size = 18,
						retry_failed = not qs_capped,
						round1_timeout = qs_capped and 2 or 3,
						min_mem_avail_kb = min_mem_kb,
					}
					local t_res = run_batch_urltest(test_ids, ut_opts)
					if ut_opts._skipped_low_mem_kb then
						logger(string.format(
							"订阅工作流【%s】：可用内存较低（%d MB < %d MB），已跳过临时核心派生测速以防小内存设备 OOM。",
							rmk,
							math.floor(ut_opts._skipped_low_mem_kb / 1024 + 0.5),
							math.floor(min_mem_kb / 1024 + 0.5)
						))
					end
					local ok_cnt, fail_cnt, skip_cnt, best_ms = 0, 0, 0, nil
					local dead_unprotected = {}
					for _, nid in ipairs(test_ids) do
						local r = t_res[nid]
						if r and r.ok and r.ms then
							ok_cnt = ok_cnt + 1
							if not best_ms or r.ms < best_ms then best_ms = r.ms end
						elseif r and r.code == "skip" then
							skip_cnt = skip_cnt + 1
						else
							fail_cnt = fail_cnt + 1
							if not protected[nid] then
								dead_unprotected[#dead_unprotected + 1] = nid
							end
						end
					end

					local probed_cnt = ok_cnt + fail_cnt
					if probed_cnt > 0 then
						local removed_cnt = 0
						if wf == 2 and not qs_capped and #dead_unprotected > 0 then
							local fail_ratio = fail_cnt / math.max(1, probed_cnt)
							if ok_cnt == 0 or fail_ratio >= 0.70 then
								logger(string.format("订阅工作流【%s】：触发防误删熔断（超时率 %d%% >= 70%%，疑似本地网络波动），已保留全部节点。", rmk, math.floor(fail_ratio * 100 + 0.5)))
							else
								for _, d_id in ipairs(dead_unprotected) do
									cur:delete(c_config, d_id)
									removed_cnt = removed_cnt + 1
								end
								any_changed = true
							end
						end

						-- Collect remaining nodes in UCI order and sort group nodes ascending by measured latency
						-- (online fastest-first -> unprobed/skipped preserved -> confirmed timeouts sunk cleanly)
						local all_sec_order = {}
						local grp_positions = {}
						local grp_remaining = {}
						local idx_cursor = 0
						uci_foreach_c("nodes", function(nd)
							idx_cursor = idx_cursor + 1
							local nid = nd[".name"]
							all_sec_order[idx_cursor] = nid
							if trim(tostring(nd.group or "")):lower() == rmk:lower() and not tostring(nd.protocol or ""):find("^_") then
								grp_positions[#grp_positions + 1] = idx_cursor
								local r = t_res[nid]
								local sort_w
								if is_failover_info_node(nd.remarks or "") then
									sort_w = -1 -- Keep quota/expiry banner nodes pinned at top if user didn't filter them
								elseif r and r.ok and r.ms then
									sort_w = r.ms
								elseif not tested_set[nid] or (r and r.code == "skip") then
									sort_w = 500000 + idx_cursor
								else
									sort_w = 999999 + idx_cursor
								end
								grp_remaining[#grp_remaining + 1] = { id = nid, w = sort_w, orig = idx_cursor }
							end
						end)
						table.sort(grp_remaining, function(a, b)
							if a.w ~= b.w then return a.w < b.w end
							return a.orig < b.orig
						end)
						for pos_i, slot_idx in ipairs(grp_positions) do
							if grp_remaining[pos_i] then
								all_sec_order[slot_idx] = grp_remaining[pos_i].id
							end
						end
						for new_i, sec_name in ipairs(all_sec_order) do
							cur:reorder(c_config, sec_name, new_i - 1)
						end
						any_changed = true
						logger(string.format(
							"订阅工作流【%s】完成：可用 %d/%d%s%s，已按真实延迟升序重排。",
							rmk, ok_cnt, probed_cnt,
							best_ms and string.format("（最快 %dms）", best_ms) or "",
							(removed_cnt > 0) and string.format("，已清理 %d 个失效节点", removed_cnt) or ""
						))
					end
				end
			end
		end
	end

	if any_changed then
		uci_save_c(true)
	end
	return { changed = any_changed, active_changed = active_changed }
end

function read_delays_cache()
	local f = get_delays_cache_file()
	if not fs.access(f) then
		f = TMP_PATH .. "/delays_cache.json"
		if not fs.access(f) then return {} end
	end
	local raw = fs.readfile(f)
	local tbl = (raw and raw ~= "") and jsonc.parse(raw) or nil
	return (type(tbl) == "table") and tbl or {}
end

function record_delay_cache(nid, entry)
	nid = trim(tostring(nid or ""))
	if nid == "" or type(entry) ~= "table" then return end
	fs.mkdirr(CACHE_PATH)
	local tbl = read_delays_cache()
	entry.ts = tonumber(entry.ts) or os.time() or 0
	tbl[nid] = entry

	local keys = {}
	for k, v in pairs(tbl) do
		if type(v) == "table" then
			keys[#keys + 1] = k
		else
			tbl[k] = nil
		end
	end
	if #keys > DELAYS_CACHE_MAX then
		table.sort(keys, function(a, b)
			return (tonumber(tbl[a].ts) or 0) > (tonumber(tbl[b].ts) or 0)
		end)
		for i = DELAYS_CACHE_MAX + 1, #keys do
			tbl[keys[i]] = nil
		end
	end

	local tmp_f = get_delays_cache_file() .. ".tmp." .. tostring(nixio.getpid() or "0")
	local encoded = jsonc.stringify(tbl)
	if encoded and fs.writefile(tmp_f, encoded) then
		os.rename(tmp_f, get_delays_cache_file())
	else
		pcall(remove, tmp_f)
	end
	if entry.code == "ok" and tonumber(entry.ms) and tonumber(entry.ms) > 0 then
		pcall(sync_delays_to_smart_optimal, { [nid] = { ok = true, ms = tonumber(entry.ms), stage = "http", ts = entry.ts } })
	elseif entry.code and entry.code ~= "ok" and entry.code ~= "skip" then
		pcall(sync_delays_to_smart_optimal, { [nid] = { ok = false, ms = 0, stage = "fail", ts = entry.ts } })
	end
end

function read_node_loc_detail_cache()
	local f = get_node_loc_detail_file()
	if not fs.access(f) then
		f = TMP_PATH .. "/node_loc_detail.json"
		if not fs.access(f) then return {} end
	end
	local raw = fs.readfile(f)
	local tbl = (raw and raw ~= "") and jsonc.parse(raw) or nil
	return (type(tbl) == "table") and tbl or {}
end

function write_node_loc_cache(nid, cc, ip, org)
	nid = trim(tostring(nid or ""))
	cc = trim(tostring(cc or "")):upper()
	if nid == "" or not cc:match("^[A-Z][A-Z]$") then return false end
	local sec = uci_get_c(nid)
	if not sec or sec[".type"] ~= "nodes" or (sec.protocol and sec.protocol:find("^_")) then
		return false
	end

	fs.mkdirr(CACHE_PATH)
	local now = os.time() or 0
	local cache_file = CACHE_PATH .. "/node_loc.cache"
	local existing = {}
	local order = {}
	if fs.access(cache_file) then
		for line in (fs.readfile(cache_file) or ""):gmatch("[^\r\n]+") do
			local enid, ecc, ets = line:match("^([^|]+)|([A-Za-z][A-Za-z])|(%d+)$")
			if enid and ecc and enid ~= nid and ((tonumber(ets) or 0) + 86400) > now then
				if not existing[enid] then
					order[#order + 1] = enid
				end
				existing[enid] = ecc:upper() .. "|" .. tostring(ets)
			end
		end
	end
	order[#order + 1] = nid
	existing[nid] = cc .. "|" .. tostring(now)

	local start_idx = math.max(1, #order - 1000 + 1)
	local lines = {}
	for i = start_idx, #order do
		local k = order[i]
		if existing[k] then
			lines[#lines + 1] = k .. "|" .. existing[k]
		end
	end
	local tmp_c = cache_file .. ".tmp." .. tostring(nixio.getpid() or "0")
	fs.writefile(tmp_c, table.concat(lines, "\n") .. "\n")
	os.rename(tmp_c, cache_file)

	local det = read_node_loc_detail_cache()
	local rmk = sec.remarks or sec.remark or ""
	local inf_cc = infer_remark_country_code(rmk)
	det[nid] = {
		cc = cc,
		ip = trim(tostring(ip or "")),
		org = trim(tostring(org or "")),
		inferred_cc = inf_cc or "",
		mismatch = (inf_cc ~= nil and inf_cc ~= "" and inf_cc ~= cc) and true or false,
		ai_restricted = AI_RESTRICTED_CODES[cc] == true,
		ts = now,
	}
	local dkeys = {}
	for k, v in pairs(det) do
		if type(v) == "table" then dkeys[#dkeys + 1] = k else det[k] = nil end
	end
	if #dkeys > 1000 then
		table.sort(dkeys, function(a, b) return (tonumber(det[a].ts) or 0) > (tonumber(det[b].ts) or 0) end)
		for i = 1001, #dkeys do det[dkeys[i]] = nil end
	end
	local tmp_d = get_node_loc_detail_file() .. ".tmp." .. tostring(nixio.getpid() or "0")
	local enc_d = jsonc.stringify(det)
	if enc_d then
		fs.writefile(tmp_d, enc_d)
		os.rename(tmp_d, get_node_loc_detail_file())
	end
	return true
end

function parse_user_edited_set(val)
	local set = {}
	if type(val) == "table" then
		for _, item in ipairs(val) do
			for tok in tostring(item or ""):gmatch("[%w_%-]+") do
				set[tok] = true
			end
		end
	elseif type(val) == "string" and val ~= "" then
		for tok in val:gmatch("[%w_%-]+") do
			set[tok] = true
		end
	end
	set.user_edited = nil
	set.sub_orig = nil
	set.add_mode = nil
	return set
end

function format_user_edited_str(set_tbl)
	if type(set_tbl) ~= "table" then return "" end
	local arr = {}
	for k, v in pairs(set_tbl) do
		if v and type(k) == "string" and k ~= "" and k ~= "user_edited" and k ~= "sub_orig" and k ~= "add_mode" and k:sub(1, 1) ~= "." then
			arr[#arr + 1] = k
		end
	end
	table.sort(arr)
	return table.concat(arr, " ")
end


DEFAULT_LOCAL_BYPASS_SVCS = { "tailscale", "zerotier", "netbird", "qbittorrent", "aria2", "transmission" }

local KNOWN_LOCAL_DAEMONS = {
	{ id = "tailscale", label = "Tailscale", cat = "vpn", default_on = true },
	{ id = "zerotier", label = "ZeroTier", cat = "vpn", default_on = true },
	{ id = "netbird", label = "NetBird", cat = "vpn", default_on = true },
	{ id = "qbittorrent", label = "qBittorrent", cat = "dl", default_on = true },
	{ id = "aria2", label = "Aria2", cat = "dl", default_on = true },
	{ id = "transmission", label = "Transmission", cat = "dl", default_on = true },
	{ id = "adguardhome", label = "AdGuardHome", cat = "dns" },
	{ id = "mosdns", label = "MosDNS", cat = "dns" },
	{ id = "smartdns", label = "SmartDNS", cat = "dns" },
	{ id = "alist", label = "AList", cat = "nas" },
	{ id = "openlist", label = "OpenList", cat = "nas" },
	{ id = "syncthing", label = "Syncthing", cat = "nas" },
	{ id = "dockerd", label = "Docker", cat = "sys" },
	{ id = "samba4", label = "Samba", cat = "nas" },
	{ id = "ksmbd", label = "KSMBD", cat = "nas" },
	{ id = "frpc", label = "FRP (frpc)", cat = "vpn" },
	{ id = "cloudflared", label = "Cloudflared", cat = "vpn" },
	{ id = "ddns", label = "DDNS", cat = "sys" },
}

function is_cgroup_control_name(name)
	local s = tostring(name or ""):lower()
	if s == "" then return true end
	if s:find("^cgroup%.") or s:find("^cpu%.") or s:find("^cpuset%.")
		or s:find("^memory%.") or s:find("^io%.") or s:find("^pids%.")
		or s:find("^rdma%.") or s:find("^hugetlb%.") or s:find("^misc%.")
		or s:find("^irq%.") or s:find("^pressure%.") then
		return true
	end
	local cg_path = "/sys/fs/cgroup/services/" .. tostring(name)
	if fs.access(cg_path) then
		return fs.stat(cg_path, "type") ~= "dir"
	end
	return false
end

function get_effective_local_bypass_svcs(raw_val)
	if raw_val == nil then
		raw_val = uci_get_c("@global[0]", "local_bypass_svcs")
	end
	if raw_val == nil or trim(tostring(raw_val)) == "" then
		local out = {}
		for _, v in ipairs(DEFAULT_LOCAL_BYPASS_SVCS) do out[#out + 1] = v end
		return out
	end
	local s = trim(tostring(raw_val))
	if s == "none" then
		return {}
	end
	local clean, seen = {}, {}
	for tok in s:gmatch("[^%s,;]+") do
		if #tok <= 32 and tok:match("^[A-Za-z0-9_.%-]+$") and tok ~= "kwall" and tok ~= "none"
			and not is_cgroup_control_name(tok) and not seen[tok] then
			seen[tok] = true
			clean[#clean + 1] = tok
		end
	end
	return clean
end

function get_local_service_candidates()
	local sel_list = get_effective_local_bypass_svcs()
	local sel_map = {}
	for _, v in ipairs(sel_list) do sel_map[v] = true end

	local out, seen = {}, {}
	for _, item in ipairs(KNOWN_LOCAL_DAEMONS) do
		local cg_live = (fs.stat("/sys/fs/cgroup/services/" .. item.id, "type") == "dir") and true or false
		local init_ok = fs.access("/etc/init.d/" .. item.id) and true or false
		if cg_live or init_ok or item.default_on or sel_map[item.id] then
			seen[item.id] = true
			out[#out + 1] = {
				id = item.id,
				label = item.label,
				installed = (cg_live or init_ok),
				running = cg_live,
				selected = sel_map[item.id] and true or false,
			}
		end
	end

	-- Also discover any extra running non-system cgroupv2 service subdirectory or user-selected custom service
	local SKIP_SYS_CG = {
		kwall = true, kwall_server = true, dnsmasq = true, sysntpd = true,
		network = true, firewall = true, log = true, rpcd = true, uhttpd = true,
		dropbear = true, urngd = true, cron = true, sysfixtime = true, sysctl = true,
		led = true, boot = true, system = true, odhcpd = true, wpad = true,
	}
	if fs.stat("/sys/fs/cgroup/services", "type") == "dir" and fs.dir then
		local ok_d, iter = pcall(fs.dir, "/sys/fs/cgroup/services")
		if ok_d and type(iter) == "function" then
			for entry in iter do
				if entry and entry ~= "." and entry ~= ".."
					and entry:match("^[A-Za-z0-9_.%-]+$")
					and not seen[entry]
					and not SKIP_SYS_CG[entry]
					and not is_cgroup_control_name(entry)
					and fs.stat("/sys/fs/cgroup/services/" .. entry, "type") == "dir" then
					seen[entry] = true
					out[#out + 1] = {
						id = entry,
						label = entry,
						installed = true,
						running = true,
						selected = sel_map[entry] and true or false,
					}
				end
			end
		end
	end

	for _, sv in ipairs(sel_list) do
		if not seen[sv] and not is_cgroup_control_name(sv) then
			seen[sv] = true
			out[#out + 1] = {
				id = sv,
				label = sv,
				installed = fs.access("/etc/init.d/" .. sv) and true or false,
				running = (fs.stat("/sys/fs/cgroup/services/" .. sv, "type") == "dir") and true or false,
				selected = true,
			}
		end
	end
	return out, sel_list
end


-- Pure-Lua /dev/urandom + sing-box generate unified cryptographic material generator
local _B64_CHARS = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local function raw_bytes_to_b64(data)
	if nixio and nixio.bin and type(nixio.bin.b64encode) == "function" then
		return nixio.bin.b64encode(data)
	end
	local out = {}
	local len = #data
	for i = 1, len, 3 do
		local b1 = data:byte(i) or 0
		local b2 = data:byte(i + 1) or 0
		local b3 = data:byte(i + 2) or 0
		local n = b1 * 65536 + b2 * 256 + b3
		local c1 = math.floor(n / 262144) % 64 + 1
		local c2 = math.floor(n / 4096) % 64 + 1
		local c3 = math.floor(n / 64) % 64 + 1
		local c4 = n % 64 + 1
		out[#out + 1] = _B64_CHARS:sub(c1, c1) .. _B64_CHARS:sub(c2, c2)
			.. ((i + 1 <= len) and _B64_CHARS:sub(c3, c3) or "=")
			.. ((i + 2 <= len) and _B64_CHARS:sub(c4, c4) or "=")
	end
	return table.concat(out)
end

local function read_urandom_bytes(n)
	local f = io.open("/dev/urandom", "rb")
	if f then
		local b = f:read(n)
		f:close()
		if b and #b == n then
			return b
		end
	end
	local t = {}
	for i = 1, n do
		t[i] = string.char(math.random(0, 255))
	end
	return table.concat(t)
end

local function gen_random_b64_key(byte_len)
	local sb = finded_com("sing-box")
	if sb and sb ~= "" then
		local out = trim(sys.exec(string.format("%s generate rand %d --base64 2>/dev/null", util.shellquote(sb), byte_len)) or "")
		if out ~= "" and not out:find("%s") and #out >= math.floor(byte_len * 4 / 3) then
			return out
		end
	end
	return raw_bytes_to_b64(read_urandom_bytes(byte_len))
end

function gen_crypto_material(kind, param)
	kind = trim(tostring(kind or ""))
	param = trim(tostring(param or ""))
	local sb = finded_com("sing-box")

	if kind == "uuid" then
		if sb and sb ~= "" then
			local u = trim(sys.exec(util.shellquote(sb) .. " generate uuid 2>/dev/null") or "")
			if u:match("^[0-9a-fA-F%-]+$") and #u == 36 then
				return { ok = true, kind = kind, value = u:lower() }
			end
		end
		local b = read_urandom_bytes(16)
		local bytes = { b:byte(1, 16) }
		bytes[7] = (bytes[7] % 16) + 0x40
		bytes[9] = (bytes[9] % 64) + 0x80
		local hex = {}
		for i = 1, 16 do hex[i] = string.format("%02x", bytes[i]) end
		local u = string.format("%s%s%s%s-%s%s-%s%s-%s%s-%s%s%s%s%s%s", (table.unpack or unpack)(hex))
		return { ok = true, kind = kind, value = u }
	elseif kind == "ss_key" then
		local byte_len = 32
		if param == "2022-blake3-aes-128-gcm" or param == "aes-128-gcm" then
			byte_len = 16
		elseif param == "2022-blake3-aes-256-gcm" or param == "2022-blake3-chacha20-poly1305" then
			byte_len = 32
		else
			byte_len = 24
		end
		local k = gen_random_b64_key(byte_len)
		return { ok = true, kind = kind, value = k, byte_len = byte_len, method = param }
	elseif kind == "reality_short_id" then
		local b = read_urandom_bytes(8)
		local hex = {}
		for i = 1, 8 do hex[i] = string.format("%02x", b:byte(i)) end
		return { ok = true, kind = kind, value = table.concat(hex) }
	elseif kind == "reality_keypair" then
		if not sb or sb == "" then
			return { ok = false, message = i18n.translate("Sing-Box binary not found.") }
		end
		local out = sys.exec(util.shellquote(sb) .. " generate reality-keypair 2>/dev/null") or ""
		local priv = out:match("PrivateKey:%s*([A-Za-z0-9_%-%+/=]+)")
		local pub = out:match("PublicKey:%s*([A-Za-z0-9_%-%+/=]+)")
		if priv and pub then
			return { ok = true, kind = kind, private_key = priv, public_key = pub, value = priv, paired = pub }
		end
		return { ok = false, message = i18n.translate("Failed to generate REALITY keypair.") }
	elseif kind == "wg_keypair" then
		local kp = gen_wireguard_key()
		if kp and kp.private_key and kp.private_key ~= "" and kp.public_key and kp.public_key ~= "" then
			return { ok = true, kind = kind, private_key = kp.private_key, public_key = kp.public_key, value = kp.private_key, paired = kp.public_key }
		end
		return { ok = false, message = i18n.translate("Failed to generate WireGuard keypair.") }
	elseif kind == "wg_psk" then
		local psk = gen_random_b64_key(32)
		return { ok = true, kind = kind, value = psk }
	elseif kind == "ech_keypair" then
		if not sb or sb == "" then
			return { ok = false, message = i18n.translate("Sing-Box binary not found.") }
		end
		local sni = (param ~= "" and param:match("^[A-Za-z0-9%.%-]+$") and not param:find("^%-")) and param or "example.com"
		local pq_flag = ""
		local ok_v, sb_ver = check_singbox_version()
		if ok_v and is_singbox_extended(sb_ver) then
			-- Standard ECH config works across all clients; keep maximum interoperability
			pq_flag = ""
		end
		local out = sys.exec(string.format("%s generate ech-keypair --server-name %s %s 2>/dev/null",
			util.shellquote(sb), util.shellquote(sni), pq_flag)) or ""
		local ech_cfg = out:match("(-----BEGIN ECH CONFIGS-----.- -----END ECH CONFIGS-----)")
			or out:match("(-----BEGIN ECH CONFIGS-----[%s%S]-%-%-%-%-%-END ECH CONFIGS%-%-%-%-%-)")
		local ech_key = out:match("(-----BEGIN ECH KEYS-----[%s%S]-%-%-%-%-%-END ECH KEYS%-%-%-%-%-)")
		if ech_key and ech_cfg then
			return { ok = true, kind = kind, ech_key = trim(ech_key), ech_config = trim(ech_cfg), value = trim(ech_key), paired = trim(ech_cfg) }
		end
		return { ok = false, message = i18n.translate("Failed to generate ECH keypair.") }
	end

	return { ok = false, message = i18n.translate("Unsupported generator type.") }
end

-- Validate directed chain-proxy topology (self-loop, mutual A<->B cycle, and >1 hop nesting)
function validate_chain_proxy(node_id, chain_mode, hop_id, custom_nodes_map)
	node_id = trim(tostring(node_id or ""))
	chain_mode = trim(tostring(chain_mode or ""))
	hop_id = trim(tostring(hop_id or ""))

	if chain_mode ~= "1" and chain_mode ~= "2" then
		return true
	end
	if hop_id == "" then
		return false, i18n.translate("Please select a valid target node for Chain Proxy.")
	end
	if hop_id == node_id then
		return false, i18n.translate("Chain Proxy node cannot point to itself.")
	end

	local nodes_by_id = {}
	if type(custom_nodes_map) == "table" then
		nodes_by_id = custom_nodes_map
	else
		uci_foreach_c("nodes", function(s)
			if s and s[".name"] then
				nodes_by_id[s[".name"]] = s
			end
		end)
	end

	local hop_sec = nodes_by_id[hop_id]
	if not hop_sec then
		return false, i18n.translate("Selected Chain Proxy target node does not exist.")
	end
	local hop_rmk = (hop_sec.remarks and hop_sec.remarks ~= "") and hop_sec.remarks or hop_id
	local hop_proto = tostring(hop_sec.protocol or "")

	if chain_mode == "1" then
		if hop_proto == "_shunt" or hop_proto == "_iface" then
			return false, i18n.translate("Preproxy Node cannot be a Shunt or Custom Interface virtual node.")
		end
	elseif chain_mode == "2" then
		if hop_proto:find("^_") then
			return false, i18n.translate("Landing Node only supports standard proxy nodes (virtual nodes cannot be used as landing).")
		end
	end

	local function resolve_urltest_member_ids(gsec)
		if type(gsec) ~= "table" or tostring(gsec.protocol or "") ~= "_urltest" then
			return {}
		end
		if gsec.node_add_mode == "batch" and type(get_batch_nodes) == "function" then
			return get_batch_nodes(gsec) or {}
		end
		local ut = gsec.urltest_node
		if type(ut) == "table" then return ut end
		if type(ut) == "string" and ut ~= "" then return split(ut, " ") end
		return {}
	end

	-- Build set of _urltest groups that currently contain node_id, to detect reverse group-mediated cycles & 3-hop chains
	local groups_containing_self = {}
	for gid, gsec in pairs(nodes_by_id) do
		if type(gsec) == "table" and tostring(gsec.protocol or "") == "_urltest" then
			for _, mid in ipairs(resolve_urltest_member_ids(gsec)) do
				if mid == node_id then
					groups_containing_self[gid] = (gsec.remarks and gsec.remarks ~= "") and gsec.remarks or gid
					break
				end
			end
		end
	end

	-- 1. Check if target node hop_id itself has an active chain_proxy (cycle or 2-hop nesting)
	local hop_cp = tostring(hop_sec.chain_proxy or "")
	local hop_next = (hop_cp == "1" and trim(tostring(hop_sec.preproxy_node or "")))
		or (hop_cp == "2" and trim(tostring(hop_sec.to_node or "")))
		or ""
	if hop_next ~= "" then
		if hop_next == node_id then
			return false, string.format(i18n.translate("Chain Proxy cycle detected: target node '%s' already points back to this node!"), hop_rmk)
		elseif groups_containing_self[hop_next] then
			return false, string.format(i18n.translate("Chain Proxy cycle detected: target node '%s' uses Preproxy group '%s' which contains this node!"), hop_rmk, groups_containing_self[hop_next])
		end
		return false, string.format(i18n.translate("Multi-hop Chain Proxy is not supported: target node '%s' already configures its own Preproxy/Landing hop."), hop_rmk)
	end

	-- 2. When preproxy hop is a _urltest policy group, block self-inclusion & chained members (Sing-Box dependency cycle guard)
	if chain_mode == "1" and hop_proto == "_urltest" then
		local grp_members = resolve_urltest_member_ids(hop_sec)
		for _, mid in ipairs(grp_members) do
			if mid == node_id then
				return false, string.format(i18n.translate("Chain Proxy cycle detected: Preproxy policy group '%s' includes this node itself! Exclude this node from the group first."), hop_rmk)
			end
			local msec = nodes_by_id[mid]
			if type(msec) == "table" then
				local mcp = tostring(msec.chain_proxy or "")
				local mnext = (mcp == "1" and trim(tostring(msec.preproxy_node or "")))
					or (mcp == "2" and trim(tostring(msec.to_node or "")))
					or ""
				if mnext ~= "" then
					local mrmk = (msec.remarks and msec.remarks ~= "") and msec.remarks or mid
					if mnext == node_id then
						return false, string.format(i18n.translate("Chain Proxy cycle detected: member '%s' inside Preproxy group '%s' points back to this node!"), mrmk, hop_rmk)
					end
					return false, string.format(i18n.translate("Multi-hop Chain Proxy is not supported: member '%s' inside Preproxy group '%s' already configures Chain Proxy."), mrmk, hop_rmk)
				end
			end
		end
	end

	-- 3. Check if any other node already points to node_id (directly or via a _urltest group containing node_id)
	for other_id, other_sec in pairs(nodes_by_id) do
		if other_id ~= node_id and type(other_sec) == "table" then
			local o_cp = tostring(other_sec.chain_proxy or "")
			local o_ref = (o_cp == "1" and trim(tostring(other_sec.preproxy_node or "")))
				or (o_cp == "2" and trim(tostring(other_sec.to_node or "")))
				or ""
			if o_ref == node_id then
				local o_rmk = (other_sec.remarks and other_sec.remarks ~= "") and other_sec.remarks or other_id
				if other_id == hop_id then
					return false, string.format(i18n.translate("Chain Proxy cycle detected: node '%s' already points to this node!"), o_rmk)
				end
				return false, string.format(i18n.translate("Multi-hop Chain Proxy is not supported: node '%s' already uses this node as its chain hop."), o_rmk)
			elseif o_ref ~= "" and groups_containing_self[o_ref] then
				local o_rmk = (other_sec.remarks and other_sec.remarks ~= "") and other_sec.remarks or other_id
				if other_id == hop_id then
					return false, string.format(i18n.translate("Chain Proxy cycle detected: target node '%s' uses Preproxy group '%s' which contains this node!"), hop_rmk, groups_containing_self[o_ref])
				end
				return false, string.format(i18n.translate("Multi-hop Chain Proxy is not supported: node '%s' uses Preproxy group '%s' which contains this node."), o_rmk, groups_containing_self[o_ref])
			end
		end
	end

	return true
end

-- Non-blocking Sing-Box multi-hop protocol capability advisory (never blocks valid Sing-Box detour topologies)
function assess_chain_protocol_compat(front_sec, landing_sec)
	if type(front_sec) ~= "table" or type(landing_sec) ~= "table" then
		return nil
	end
	local f_proto = trim(tostring(front_sec.protocol or front_sec.socks_protocol or front_sec.type or "")):lower()
	local f_trans = trim(tostring(front_sec.transport or "")):lower()
	local l_proto = trim(tostring(landing_sec.protocol or landing_sec.socks_protocol or landing_sec.type or "")):lower()
	local l_trans = trim(tostring(landing_sec.transport or "")):lower()

	local landing_is_udp_transport = (l_proto == "hysteria2" or l_proto == "tuic"
		or l_proto == "wireguard" or l_proto == "warp" or l_proto == "masque")

	if f_proto == "http" and landing_is_udp_transport then
		return {
			level = "warn",
			code = "front_http_no_udp",
			message = i18n.translate("Protocol Warning: Front hop uses HTTP proxy (TCP-only) and cannot carry UDP packets required by the landing QUIC/WireGuard protocol."),
		}
	end
	if (l_proto == "hysteria2" or l_proto == "tuic") and f_proto ~= "_urltest" then
		return {
			level = "info",
			code = "quic_over_proxy",
			message = i18n.translate("Protocol Tip: Landing hop uses QUIC (Hysteria2/TUIC); ensure the front transit node supports UDP relay to avoid QUIC-over-TCP head-of-line blocking."),
		}
	end
	if l_trans == "xhttp" or f_trans == "xhttp" then
		return {
			level = "info",
			code = "xhttp_in_chain",
			message = i18n.translate("Protocol Tip: XHTTP split-stream transport inside a multi-hop chain increases handshake RTT and may restrict inner UDP relay."),
		}
	end
	return nil
end

-- Pre-extraction static tar.gz safety audit (tar-bomb size cap, entry cap, symlink/hardlink/device rejection, .. traversal guard, and /tmp free-space check)
function verify_tar_gz_safe(archive_path, opts)
	opts = type(opts) == "table" and opts or {}
	local max_comp = tonumber(opts.max_compressed_bytes) or (8 * 1024 * 1024)
	local max_exp = tonumber(opts.max_expanded_bytes) or (16 * 1024 * 1024)
	local max_ent = tonumber(opts.max_entries) or 256
	local target_fs = opts.target_fs or "/tmp"

	if not archive_path or archive_path == "" or not fs.access(archive_path) then
		return false, i18n.translate("Archive file does not exist.")
	end
	local comp_sz = tonumber(fs.stat(archive_path, "size") or 0) or 0
	if comp_sz < 20 then
		return false, i18n.translate("Archive file is empty or truncated.")
	end
	if comp_sz > max_comp then
		return false, i18n.translate("Archive file exceeds the maximum allowed compressed size limit.")
	end

	local fp = io.open(archive_path, "rb")
	if not fp then
		return false, i18n.translate("Unable to read archive file.")
	end
	local magic = fp:read(2) or ""
	fp:close()
	if #magic < 2 or magic:byte(1) ~= 0x1f or magic:byte(2) ~= 0x8b then
		return false, i18n.translate("Invalid archive header (gzip .tar.gz format required).")
	end

	local cmd = "LC_ALL=C tar -tvzf " .. util.shellquote(archive_path) .. " 2>/dev/null; printf '\\n__RC__:%d' $?"
	local raw = luci.sys.exec(cmd) or ""
	local list_body, rc_s = raw:match("^(.*)\n__RC__:(%d+)%s*$")
	if not list_body or tonumber(rc_s) ~= 0 then
		return false, i18n.translate("Invalid or corrupted KWall backup archive.")
	end

	local entry_cnt = 0
	local total_bytes = 0
	for line in list_body:gmatch("[^\r\n]+") do
		if line ~= "" then
			entry_cnt = entry_cnt + 1
			if entry_cnt > max_ent then
				return false, i18n.translate("Archive rejected: contains too many files.")
			end
			local mchar = line:sub(1, 1)
			if mchar ~= "-" and mchar ~= "d" then
				return false, i18n.translate("Archive rejected: symbolic links or special device files are not allowed.")
			end
			if line:find(" %-> ") or line:find(" link to ", 1, true) then
				return false, i18n.translate("Archive rejected: hard links or symbolic links are not allowed.")
			end
			-- BusyBox & GNU tar -tvzf format: perms owner/group SIZE YYYY-MM-DD HH:MM(:SS) PATH
			local sz_s, member_path = line:match("^%S+%s+%S+%s+(%d+)%s+%d%d%d%d%-%d%d%-%d%d%s+[%d:]+%s+(.+)$")
			if not sz_s then
				sz_s, member_path = line:match("^%S+%s+%S+%s+(%d+)%s+%a+%s+%d+%s+[%d:]+%s+(.+)$")
			end
			if not sz_s or not member_path then
				return false, i18n.translate("Archive rejected: unrecognized tar entry metadata.")
			end
			total_bytes = total_bytes + (tonumber(sz_s) or 0)
			if total_bytes > max_exp then
				return false, i18n.translate("Archive rejected: uncompressed payload exceeds the 16 MB safety limit.")
			end
			if member_path:find("%c") or member_path:sub(1, 1) == "/" then
				return false, i18n.translate("Archive rejected: unsafe absolute or control-character member path.")
			end
			for seg in member_path:gmatch("[^/]+") do
				if seg == ".." then
					return false, i18n.translate("Archive rejected: path traversal (..) is not allowed.")
				end
			end
		end
	end

	if entry_cnt == 0 then
		return false, i18n.translate("Archive rejected: archive contains no files.")
	end

	local df_out = luci.sys.exec("df -Pk " .. util.shellquote(target_fs) .. " 2>/dev/null") or ""
	local avail_kb = nil
	for ln in df_out:gmatch("[^\r\n]+") do
		local ak = ln:match("^%S+%s+%d+%s+%d+%s+(%d+)%s+")
		if ak then avail_kb = tonumber(ak) end
	end
	local need_kb = math.ceil(total_bytes / 1024) + 2048
	if avail_kb and avail_kb < need_kb then
		return false, i18n.translate("Insufficient free memory in /tmp to safely extract this archive.")
	end

	return true, { entries = entry_cnt, total_bytes = total_bytes }
end

function get_router_lan_ipv4()
	local raw_lip = uci:get("network", "lan", "ipaddr")
	if type(raw_lip) == "table" then raw_lip = raw_lip[1] end
	local lip = trim(tostring(raw_lip or ""))
	if lip:find("%s") then lip = lip:match("^(%S+)") or lip end
	if lip:find("/") then lip = lip:match("^([^/]+)") or lip end
	if datatypes.ip4addr(lip) then
		return lip
	end
	local out = luci.sys.exec("ip -4 -o addr show br-lan 2>/dev/null || ip -4 -o addr show lan 2>/dev/null") or ""
	local cand = out:match("inet%s+([%d%.]+)")
	if cand and datatypes.ip4addr(cand) then
		return cand
	end
	return ""
end

-- On-demand port conflict process attribution (extracts ONLY binary short name + PID; never leaks cmdline arguments)
function find_port_conflict_holder(port_num, raw_probe_output)
	local p = tonumber(port_num)
	if not p or p < 1 or p > 65535 then return nil end
	local out = raw_probe_output
	if type(out) ~= "string" then
		out = luci.sys.exec("ss -tulnp 2>/dev/null || netstat -tulnp 2>/dev/null") or ""
	end
	local p_str = tostring(p)
	for line in out:gmatch("[^\r\n]+") do
		-- Match :PORT followed by whitespace in local address column
		local has_port = false
		for tok in line:gmatch("%S+") do
			local tp = tok:match(":(%d+)$")
			if tp == p_str then
				has_port = true
				break
			end
		end
		if has_port then
			-- ss format: users:(("mosdns",pid=2140,fd=7))
			local s_proc, s_pid = line:match('users:%(%("([^"]+)",pid=(%d+)')
			if s_proc and s_pid then
				local clean_p = s_proc:match("([^/]+)$") or s_proc
				return { proc = clean_p, pid = tonumber(s_pid) }
			end
			-- BusyBox/netstat -tulnp format: 2140/mosdns
			local n_pid, n_proc = line:match("%s(%d+)/([%w_%-%.]+)%s*$")
			if not n_pid then
				n_pid, n_proc = line:match("%s(%d+)/([^%s/]+)")
			end
			if n_pid and n_proc then
				local clean_p = n_proc:match("([^/]+)$") or n_proc
				return { proc = clean_p, pid = tonumber(n_pid) }
			end
		end
	end
	return nil
end

function explain_core_startup_error(raw_reason, port_lookup_fn)
	local msg = trim(tostring(raw_reason or ""))
	if msg == "" then return msg end
	local low = msg:lower()
	local lookup = type(port_lookup_fn) == "function" and port_lookup_fn or find_port_conflict_holder

	if low:find("address already in use", 1, true) or (low:find("bind:", 1, true) and low:find("in use", 1, true)) then
		local port = msg:match(":(%d+)[^:%d]*address already in use")
			or msg:match("listen [^:]*:(%d+)")
			or msg:match(":(%d+)")
		if port then
			local holder = lookup(tonumber(port))
			if holder and holder.proc then
				return msg .. string.format(" → " .. i18n.translate("Port %s is occupied by %s (PID %s); change port or stop the conflicting service."), tostring(port), tostring(holder.proc), tostring(holder.pid or "?"))
			end
			return msg .. string.format(" → " .. i18n.translate("Port %s is already occupied by another local service."), tostring(port))
		end
	elseif low:find("/dev/net/tun", 1, true) or (low:find("tun", 1, true) and low:find("no such file or directory", 1, true)) then
		return msg .. " → " .. i18n.translate("Kernel TUN driver (/dev/net/tun) is missing; install kmod-tun or switch TCP/UDP forwarding to TProxy/Redirect.")
	elseif low:find("x509:", 1, true) and (low:find("expired", 1, true) or low:find("not yet valid", 1, true)) then
		return msg .. " → " .. i18n.translate("TLS certificate time validation failed; check router system clock or server certificate expiry.")
	elseif low:find("unknown method", 1, true) or low:find("unsupported cipher", 1, true) then
		return msg .. " → " .. i18n.translate("Node uses a deprecated cipher rejected by Sing-Box; switch to AEAD (aes-128-gcm / chacha20-ietf-poly1305) or 2022-blake3.")
	end
	return msg
end

function is_self_dns_port53_loop(addr_str, lan_ip)
	local v = trim(tostring(addr_str or ""))
	if v == "" then return false end
	v = v:match("^([^,]+)") or v
	v = v:gsub("^%a[%w%+%-%.]*://", ""):gsub("/.*$", "")
	local host, port = v:match("^%[([^%]]+)%]:(%d+)$")
	if not host then host, port = v:match("^%[([^%]]+)%]$"), nil end
	if not host then host, port = v:match("^([^:#]+)[:#](%d+)$") end
	if not host then
		if datatypes.ip6addr(v) then
			host, port = v, nil
		else
			host, port = v, nil
		end
	end
	host = trim(tostring(host or "")):lower()
	local pnum = tonumber(port) or 53
	if pnum ~= 53 then
		return false
	end
	local lip = trim(tostring(lan_ip or "")):lower()
	if host == "127.0.0.1" or host == "::1" or host == "0.0.0.0" or host == "::" or host == "localhost" or (lip ~= "" and host == lip) then
		return true
	end
	return false
end

function audit_dns_topology(custom_cfg)
	local warnings = {}
	local lan_ip = (custom_cfg and custom_cfg.lan_ip) or get_router_lan_ipv4()
	local d_mode = (custom_cfg and custom_cfg.direct_dns_mode) or uci_get_c("@global[0]", "direct_dns_mode") or "udp"
	local d_val = (d_mode == "doh" or d_mode == "http3")
		and ((custom_cfg and custom_cfg.direct_dns_doh) or uci_get_c("@global[0]", "direct_dns_doh") or "")
		or ((custom_cfg and custom_cfg.direct_dns) or uci_get_c("@global[0]", "direct_dns") or "")
	local r_mode = (custom_cfg and custom_cfg.v2ray_dns_mode) or uci_get_c("@global[0]", "v2ray_dns_mode") or "doh"
	local r_val = (r_mode == "doh" or r_mode == "http3")
		and ((custom_cfg and custom_cfg.remote_dns_doh) or uci_get_c("@global[0]", "remote_dns_doh") or "")
		or ((custom_cfg and custom_cfg.remote_dns) or uci_get_c("@global[0]", "remote_dns") or "")

	if is_self_dns_port53_loop(d_val, lan_ip) then
		warnings[#warnings + 1] = {
			level = "error",
			code = "DIRECT_DNS_LOOP_53",
			message = i18n.translate("Direct DNS points to router port 53 (127.0.0.1 / LAN IP), creating a dnsmasq <-> Sing-Box forwarding loop! Use an external DNS IP or a non-53 local upstream port."),
		}
	end
	if is_self_dns_port53_loop(r_val, lan_ip) then
		warnings[#warnings + 1] = {
			level = "error",
			code = "REMOTE_DNS_LOOP_53",
			message = i18n.translate("Remote DNS points to router local port 53, which causes recursive DNS resolution failure."),
		}
	end

	-- Check if Direct DoH uses a domain hostname WITHOUT a bootstrap IP (,IP) while active node is also a domain
	if (d_mode == "doh" or d_mode == "http3") and d_val ~= "" then
		local url_part, boot_ip = d_val:match("^([^,]+),%s*(.+)$")
		url_part = url_part or d_val
		local doh_host = url_part:gsub("^https?://", ""):gsub("[/:?#].*$", ""):gsub("^%[([^%]]+)%]$", "%1")
		if doh_host ~= "" and not datatypes.ipaddr(doh_host) and (not boot_ip or not datatypes.ipaddr(trim(boot_ip))) then
			warnings[#warnings + 1] = {
				level = "warn",
				code = "DIRECT_DOH_NO_BOOTSTRAP_IP",
				message = string.format(i18n.translate("Direct DoH (%s) uses a domain without a bootstrap IP (,IP); append ',223.5.5.5' or ',1.1.1.1' to avoid cold-boot resolution deadlock."), doh_host),
			}
		end
	end

	return warnings
end


-- [[ r45: HTTP ETag/304 Metadata & Per-Node Unlock Cache Helpers ]]
ETAG_META_PATH = "/etc/" .. c_config .. "/rules_cache/.http_etag_meta.json"
ETAG_RAM_HIT_PATH = CACHE_PATH .. "/etag_304_hits.json"
UNLOCK_NODES_CACHE_PATH = CACHE_PATH .. "/unlock_nodes_cache.json"

local function sanitize_http_cond_token(val)
	local s = trim(tostring(val or ""))
	if s == "" or #s > 180 then return "" end
	if s:find("[\r\n%z`$'\\]") then return "" end
	return s
end

function extract_etag_and_lastmod(header_str)
	if type(header_str) ~= "string" or header_str == "" then return "", "" end
	local etag, last_mod = "", ""
	for line in header_str:gmatch("[^\r\n]+") do
		local k, v = line:match("^%s*([%w%-]+)%s*:%s*(.-)%s*$")
		if k and v then
			local kl = k:lower()
			if kl == "etag" then
				local clean = sanitize_http_cond_token(v)
				if clean ~= "" then etag = clean end
			elseif kl == "last-modified" then
				local clean = sanitize_http_cond_token(v)
				if clean ~= "" then last_mod = clean end
			end
		end
	end
	return etag, last_mod
end

function read_http_etag_map()
	if not fs.access(ETAG_META_PATH) then return {} end
	local ok, tbl = pcall(jsonc.parse, fs.readfile(ETAG_META_PATH) or "")
	return (ok and type(tbl) == "table") and tbl or {}
end

function read_http_etag_entry(url, target_file)
	local u = trim(tostring(url or ""))
	if u == "" or not target_file or target_file == "" then return nil end
	local sz = tonumber(fs.stat(target_file, "size") or 0) or 0
	if sz <= 0 then return nil end
	local map = read_http_etag_map()
	local rec = map[u]
	if type(rec) ~= "table" then return nil end
	local etag = sanitize_http_cond_token(rec.etag)
	local lm = sanitize_http_cond_token(rec.last_modified)
	if etag == "" and lm == "" then return nil end
	return { etag = etag, last_modified = lm }
end

function build_conditional_curl_headers(url, target_file, force_bypass)
	if force_bypass then return {} end
	local rec = read_http_etag_entry(url, target_file)
	if not rec then return {} end
	local hdrs = {}
	if rec.etag ~= "" then
		hdrs[#hdrs + 1] = "-H " .. util.shellquote("If-None-Match: " .. rec.etag)
	end
	if rec.last_modified ~= "" then
		hdrs[#hdrs + 1] = "-H " .. util.shellquote("If-Modified-Since: " .. rec.last_modified)
	end
	return hdrs
end

function save_http_etag_from_headers(url, header_str)
	local u = trim(tostring(url or ""))
	if u == "" then return false end
	local etag, last_mod = extract_etag_and_lastmod(header_str)
	if etag == "" and last_mod == "" then return false end
	local map = read_http_etag_map()
	local prev = map[u]
	if type(prev) == "table" and prev.etag == etag and prev.last_modified == last_mod then
		return false
	end
	map[u] = {
		etag = etag ~= "" and etag or nil,
		last_modified = last_mod ~= "" and last_mod or nil,
		ts = os.time(),
	}
	-- Cap map to 64 entries so it never grows unbounded
	local keys = {}
	for k, v in pairs(map) do
		keys[#keys + 1] = { k = k, ts = (type(v) == "table" and tonumber(v.ts)) or 0 }
	end
	if #keys > 64 then
		table.sort(keys, function(a, b) return a.ts > b.ts end)
		local trimmed = {}
		for i = 1, 64 do trimmed[keys[i].k] = map[keys[i].k] end
		map = trimmed
	end
	fs.mkdirr("/etc/" .. c_config .. "/rules_cache")
	local tmp = ETAG_META_PATH .. ".tmp"
	fs.writefile(tmp, jsonc.stringify(map))
	os.rename(tmp, ETAG_META_PATH)
	return true
end

function record_etag_304_ram_hit(rule_key, url)
	local rk = trim(tostring(rule_key or ""))
	if rk == "" then return end
	fs.mkdirr(CACHE_PATH)
	local tbl = {}
	if fs.access(ETAG_RAM_HIT_PATH) then
		local ok, parsed = pcall(jsonc.parse, fs.readfile(ETAG_RAM_HIT_PATH) or "")
		if ok and type(parsed) == "table" then tbl = parsed end
	end
	tbl[rk] = { ts = os.time(), url = trim(tostring(url or "")) }
	fs.writefile(ETAG_RAM_HIT_PATH, jsonc.stringify(tbl))
end

function get_node_unlock_sig(nsec)
	if type(nsec) ~= "table" then return "" end
	return table.concat({
		tostring(nsec.type or ""),
		tostring(nsec.protocol or ""),
		tostring(nsec.address or ""),
		tostring(nsec.port or nsec.hysteria2_hop or ""),
		tostring(nsec.chain_proxy or ""),
		tostring(nsec.preproxy_node or ""),
		tostring(nsec.to_node or ""),
	}, "|")
end


-- [[ r52: Hiddify-Inspired Zero-Side-Effect Helpers (Top 1, Top 3, Top 4, Top 7, Top 8B) ]]

TRACE_SESSION_FILE = CACHE_PATH .. "/trace_session.json"
SPEED_CACHE_FILE = CACHE_PATH .. "/speed_test.json"
SUB_DIAG_FILE = CACHE_PATH .. "/sub_diag.json"

function read_trace_session()
	if not fs.access(TRACE_SESSION_FILE) then
		return { active = false }
	end
	local ok, tbl = pcall(jsonc.parse, fs.readfile(TRACE_SESSION_FILE) or "")
	if not ok or type(tbl) ~= "table" then
		pcall(fs.remove, TRACE_SESSION_FILE)
		return { active = false }
	end
	local now_ts = os.time() or 0
	local until_ts = tonumber(tbl.until_ts) or 0
	if until_ts <= 0 or (now_ts > 0 and now_ts >= until_ts) then
		pcall(fs.remove, TRACE_SESSION_FILE)
		return { active = false, expired = true, prev_level = tbl.prev_level or "warn" }
	end
	return {
		active = true,
		until_ts = until_ts,
		started_ts = tonumber(tbl.started_ts) or now_ts,
		left_sec = math.max(1, until_ts - now_ts),
		prev_level = tostring(tbl.prev_level or "warn"),
	}
end

function start_trace_session(duration_sec)
	local dur = math.min(1800, math.max(60, tonumber(duration_sec) or 600))
	local cur_st = read_trace_session()
	local prev_lv = (cur_st.active and cur_st.prev_level) or tostring(uci_get_c("@global[0]", "loglevel") or "warn")
	local now_ts = os.time() or 0
	local until_ts = now_ts + dur
	fs.mkdirr(CACHE_PATH)
	local payload = jsonc.stringify({
		started_ts = now_ts,
		until_ts = until_ts,
		prev_level = prev_lv,
	})
	fs.writefile(TRACE_SESSION_FILE, payload or "{}")
	return {
		active = true,
		started_ts = now_ts,
		until_ts = until_ts,
		left_sec = dur,
		prev_level = prev_lv,
	}
end

function stop_trace_session()
	local cur_st = read_trace_session()
	pcall(fs.remove, TRACE_SESSION_FILE)
	pcall(fs.remove, TMP_PATH .. "/trace_session.json")
	return {
		active = false,
		was_active = (cur_st.active or cur_st.expired) and true or false,
		prev_level = cur_st.prev_level or tostring(uci_get_c("@global[0]", "loglevel") or "warn"),
	}
end

function apply_runtime_core_loglevel(target_level, need_file_open)
	local lv = trim(tostring(target_level or "warn")):lower()
	local sb_lv = "warn"
	if lv == "debug" or lv == "info" or lv == "error" then
		sb_lv = lv
	end
	local clash_lv = (sb_lv == "warn") and "warning" or sb_lv
	if tostring(uci_get_c("@global[0]", "enabled") or "0") ~= "1" then
		return { ok = true, mode = "idle", level = sb_lv }
	end

	local gcfg_path = TMP_PATH .. "/acl/default/global.json"
	local gcfg = nil
	local file_already_open = false
	if fs.access(gcfg_path) then
		local ok_p, parsed = pcall(jsonc.parse, fs.readfile(gcfg_path) or "")
		if ok_p and type(parsed) == "table" then
			gcfg = parsed
			local lsec = type(parsed.log) == "table" and parsed.log or nil
			if lsec and lsec.disabled ~= true and type(lsec.output) == "string" and lsec.output ~= "" and lsec.output ~= "/dev/null" then
				file_already_open = true
			end
		end
	end

	local user_log_off = (tostring(uci_get_c("@global[0]", "log_node") or "1") == "0")
	local function sync_disk_json_level(new_lv)
		if type(gcfg) == "table" and type(gcfg.log) == "table" then
			gcfg.log.level = new_lv
			local enc = jsonc.stringify(gcfg)
			if enc and #enc > 2 then
				fs.writefile(gcfg_path, enc .. "\n")
			end
		end
	end

	if (not need_file_open) or file_already_open then
		local api_port = get_cache_var("CLASH_API_PORT")
		if api_port and api_port ~= "" then
			local secret_f = TMP_PATH .. "/clash_api.secret"
			local secret = fs.access(secret_f) and trim(fs.readfile(secret_f) or "") or ""
			local req_lv = (not need_file_open and user_log_off) and "silent" or clash_lv
			local _, code = hot_clash_req(api_port, secret, "PATCH", "/configs", { ["log-level"] = req_lv })
			if code ~= 200 and code ~= 204 then
				if req_lv == "silent" then
					_, code = hot_clash_req(api_port, secret, "PATCH", "/configs", { ["log-level"] = "error" })
				elseif req_lv == "warning" then
					_, code = hot_clash_req(api_port, secret, "PATCH", "/configs", { ["log-level"] = "warn" })
				end
			end
			if code == 200 or code == 204 then
				sync_disk_json_level((not need_file_open and user_log_off) and "error" or sb_lv)
				return { ok = true, mode = "clash_api", level = sb_lv }
			end
		end
	end

	if need_file_open then
		sys.call("(/usr/share/" .. c_config .. "/app.sh fast_core_reload 1 || /etc/init.d/" .. c_config .. " reload) </dev/null >/dev/null 2>&1 &")
		return { ok = true, mode = "fast_core", level = sb_lv }
	end

	sync_disk_json_level(user_log_off and "error" or sb_lv)
	return { ok = true, mode = "staged", level = sb_lv }
end

function read_speed_cache()
	local f = SPEED_CACHE_FILE
	if not fs.access(f) then
		f = TMP_PATH .. "/speed_test.json"
		if not fs.access(f) then return {} end
	end
	local ok, tbl = pcall(jsonc.parse, fs.readfile(f) or "")
	return (ok and type(tbl) == "table") and tbl or {}
end

function record_speed_cache(nid, entry)
	nid = trim(tostring(nid or ""))
	if nid == "" or type(entry) ~= "table" then return end
	fs.mkdirr(CACHE_PATH)
	local tbl = read_speed_cache()
	entry.ts = tonumber(entry.ts) or os.time() or 0
	tbl[nid] = entry
	local keys = {}
	for k, v in pairs(tbl) do
		if type(v) == "table" then keys[#keys + 1] = k else tbl[k] = nil end
	end
	if #keys > 300 then
		table.sort(keys, function(a, b) return (tonumber(tbl[a].ts) or 0) > (tonumber(tbl[b].ts) or 0) end)
		for i = 301, #keys do tbl[keys[i]] = nil end
	end
	local tmp_f = SPEED_CACHE_FILE .. ".tmp." .. tostring(nixio.getpid() or "0")
	local enc = jsonc.stringify(tbl)
	if enc and fs.writefile(tmp_f, enc) then
		os.rename(tmp_f, SPEED_CACHE_FILE)
	else
		pcall(fs.remove, tmp_f)
	end
end

function format_speed_mbps(bps)
	local mbps = (tonumber(bps) or 0) * 8 / 1000000
	if mbps <= 0 then return "0", 0, "red" end
	local str
	if mbps < 1 then
		str = string.format("%.2f", mbps)
	elseif mbps < 10 then
		str = string.format("%.1f", mbps)
	else
		str = tostring(math.floor(mbps + 0.5))
	end
	local tier = (mbps >= 10) and "green" or ((mbps >= 2) and "amber" or "red")
	return str, mbps, tier
end

-- Top 8B: Strict single-node on-demand 2MB / 5s throughput micro-test (never batch, never cron)
function run_single_node_speed_microtest(nid)
	nid = trim(tostring(nid or ""))
	if nid == "" then
		return { ok = false, error = i18n.translate("Invalid node ID.") }
	end
	local nsec = uci_get_c(nid)
	if not nsec or tostring(nsec.protocol or "") == "_shunt" then
		return { ok = false, error = i18n.translate("This virtual node does not support single-node throughput micro-testing.") }
	end
	local now_ts = os.time() or 0
	local out_rec = nil
	local _, h_err = run_batch_singbox_harness({ nid }, function(ready_items, _, work_dir)
		local it = ready_items[1]
		if not it then return end
		local px = string.format("socks5h://%s:%d", it.host or "127.0.0.1", tonumber(it.port))

		-- Phase 1: 4 rapid lightweight 204 RTT samples to compute Median Latency & Jitter (±ms)
		local rtt_samples = {}
		local jf = work_dir .. "/jit.txt"
		local jit_cmd = string.format(
			"/usr/bin/curl -ks -o /dev/null -x %s --connect-timeout 2 --max-time 2 -w '%%{http_code}:%%{time_pretransfer}:%%{time_starttransfer}\n' "
			.. "'https://cp.cloudflare.com/generate_204?s=1' 'https://cp.cloudflare.com/generate_204?s=2' "
			.. "'https://cp.cloudflare.com/generate_204?s=3' 'https://cp.cloudflare.com/generate_204?s=4' > %s 2>/dev/null",
			util.shellquote(px),
			util.shellquote(jf)
		)
		sys.call(jit_cmd)
		local jraw = fs.access(jf) and (fs.readfile(jf) or "") or ""
		pcall(fs.remove, jf)
		for line in jraw:gmatch("[^\r\n]+") do
			local jc, jpre, jst = line:match("^%s*(%d+):([%d%.]+):([%d%.]+)%s*$")
			jc, jpre, jst = tonumber(jc), tonumber(jpre) or 0, tonumber(jst) or 0
			if jc and jc >= 200 and jc < 400 and jst > 0 then
				local rtt_s = (jpre > 0 and jst > jpre) and (jst - jpre) or jst
				local ms = math.max(1, math.floor(rtt_s * 1000 + 0.5))
				if ms <= 5000 then
					rtt_samples[#rtt_samples + 1] = ms
				end
			end
		end
		local median_ms, jitter_ms = nil, nil
		if #rtt_samples >= 1 then
			if #rtt_samples >= 2 then
				local diff_sum = 0
				for idx = 2, #rtt_samples do
					diff_sum = diff_sum + math.abs(rtt_samples[idx] - rtt_samples[idx - 1])
				end
				jitter_ms = math.floor((diff_sum / (#rtt_samples - 1)) + 0.5)
			else
				jitter_ms = 0
			end
			local sorted = clone(rtt_samples)
			table.sort(sorted)
			local mid = math.floor((#sorted + 1) / 2)
			if (#sorted % 2) == 0 then
				median_ms = math.floor(((sorted[mid] + sorted[mid + 1]) / 2) + 0.5)
			else
				median_ms = sorted[mid]
			end
		end

		-- Phase 2: Bounded <=4MB / 5s steady-state post-handshake throughput measurement
		local urls = {
			"https://speed.cloudflare.com/__down?bytes=4000000",
			"https://cachefly.cachefly.net/5mb.test",
		}
		for _, u in ipairs(urls) do
			local rf = work_dir .. "/spd.txt"
			local cmd = string.format(
				"/usr/bin/curl -ksL -r 0-3999999 -o /dev/null -x %s --connect-timeout 3 --max-time 5 -w '%%{http_code}:%%{size_download}:%%{time_starttransfer}:%%{time_total}' %s > %s 2>/dev/null; printf ':%%s' $? >> %s",
				util.shellquote(px),
				util.shellquote(u),
				util.shellquote(rf),
				util.shellquote(rf)
			)
			sys.call(cmd)
			local raw = fs.access(rf) and (fs.readfile(rf) or "") or ""
			pcall(fs.remove, rf)
			local hcode, dl_sz, t_start, t_tot, crc = raw:match("^%s*(%d+):([%d%.]+):([%d%.]+):([%d%.]+):?(%d*)%s*$")
			hcode, dl_sz, t_start, t_tot, crc = tonumber(hcode), tonumber(dl_sz) or 0, tonumber(t_start) or 0, tonumber(t_tot) or 0, tonumber(crc) or 0
			-- Accept partial download even if curl hit --max-time 5 (exit 28) as long as >= 64KB transferred cleanly!
			if hcode and hcode >= 200 and hcode < 400 and dl_sz >= 65536 and t_tot > 0 then
				local xfer_sec = t_tot - ((t_start > 0 and t_start < t_tot) and t_start or 0)
				if xfer_sec < 0.03 then xfer_sec = math.max(0.03, t_tot) end
				local bps = dl_sz / xfer_sec
				local mbps_str, mbps_num, tier = format_speed_mbps(bps)
				out_rec = {
					ok = true,
					mbps = tonumber(string.format("%.2f", mbps_num)) or mbps_num,
					mbps_str = mbps_str,
					median_ms = median_ms,
					jitter_ms = jitter_ms,
					samples = #rtt_samples,
					tier = tier,
					bytes = math.floor(dl_sz),
					ts = now_ts,
				}
				break
			end
		end
		if not out_rec then
			out_rec = {
				ok = false,
				tier = "red",
				error = i18n.translate("Throughput test timed out or blocked"),
				ts = now_ts,
			}
		end
	end, { chunk_size = 1 })

	if not out_rec then
		out_rec = {
			ok = false,
			tier = "red",
			error = h_err or i18n.translate("Failed to start test harness"),
			ts = now_ts,
		}
	end
	record_speed_cache(nid, out_rec)
	return out_rec
end

-- Top 1: Pure passive zero-packet Active Path Health & Fastest Healthy Alternative evaluator
function evaluate_active_path_health()
	local default_acl_on = (get_cache_var("ENABLED_DEFAULT_ACL") == "1")
	if not default_acl_on then return nil end
	local cfg_node = uci_get_c("@global[0]", "node") or ""
	local run_node = get_cache_var("ACL_GLOBAL_node") or cfg_node
	if not run_node or run_node == "" or run_node == "nil" then return nil end

	local dcache = read_delays_cache()
	local rtt_map = read_smart_rtt_map("socks_failover")
	local now_ts = os.time() or 0
	local FRESH_FAIL_WINDOW = 1800 -- Only flag degraded on probe results within the last 30 minutes

	local function get_node_passive_health(nid)
		if not nid or nid == "" or nid:find("^_") then
			return "untested", nil, nil
		end
		local d = dcache[nid]
		local r = rtt_map[nid]
		local d_ts = (type(d) == "table") and (tonumber(d.ts) or 0) or 0
		local r_ts = (type(r) == "table") and (tonumber(r.ts) or 0) or 0
		if d and d_ts >= r_ts then
			if d.code == "ok" and tonumber(d.ms) and tonumber(d.ms) > 0 then
				return "ok", tonumber(d.ms), nil
			elseif d.code and d.code ~= "ok" and (now_ts <= 0 or (now_ts - d_ts) <= FRESH_FAIL_WINDOW) then
				return "failed", nil, tostring(d.label or d.code)
			end
		end
		if r then
			if r.stage ~= "fail" and tonumber(r.rtt) and tonumber(r.rtt) > 0 then
				return "ok", tonumber(r.rtt), nil
			elseif r.stage == "fail" and (now_ts <= 0 or r_ts == 0 or (now_ts - r_ts) <= FRESH_FAIL_WINDOW) then
				return "failed", nil, i18n.translate("Timeout")
			end
		end
		return "untested", nil, nil
	end

	local fo_active = (get_cache_var("FAILOVER_ACTIVE") == "1")
	local leaf_id = run_node
	local context_mode = "direct_node"
	local shunt_id = nil

	if run_node == "socks_failover" or (fo_active and get_cache_var("FAILOVER_TARGET") == "global") then
		leaf_id = get_cache_var("socks_failover") or get_cache_var("FAILOVER_MAIN_NODE") or cfg_node
		context_mode = "failover"
	else
		local nsec = uci_get_c(run_node)
		if type(nsec) ~= "table" then return nil end
		if nsec.protocol == "_shunt" then
			shunt_id = run_node
			context_mode = "shunt"
			if fo_active and get_cache_var("FAILOVER_SHUNT_NODE") == run_node then
				leaf_id = get_cache_var("socks_failover") or nsec.default_node
			else
				local ok_su, s_util = pcall(require, "luci.kwall.util_simple_shunt")
				leaf_id = (ok_su and s_util and s_util.get_effective_default_node and s_util.get_effective_default_node(nsec)) or nsec.default_node
			end
		elseif nsec.protocol == "_urltest" then
			context_mode = "urltest"
			local children = (nsec.node_add_mode == "batch") and get_batch_nodes(nsec) or nsec.urltest_node
			if type(children) == "string" then
				local t = {}; for w in children:gmatch("%S+") do t[#t + 1] = w end; children = t
			end
			children = type(children) == "table" and children or {}
			if #children == 0 then
				leaf_id = nil
			else
				-- URLTest group is only degraded if EVERY tested child failed and zero child is ok/untested
				local any_ok_or_untested = false
				local best_c, best_ms = children[1], nil
				for _, cid in ipairs(children) do
					local st, cms = get_node_passive_health(cid)
					if st == "ok" then
						any_ok_or_untested = true
						if not best_ms or cms < best_ms then best_ms = cms; best_c = cid end
					elseif st == "untested" then
						any_ok_or_untested = true
					end
				end
				if any_ok_or_untested then
					return { degraded = false, mode = "urltest", active_id = best_c, active_ms = best_ms }
				end
				leaf_id = children[1]
			end
		elseif nsec.protocol == "_iface" then
			return { degraded = false, mode = "iface" }
		end
	end

	if not leaf_id or leaf_id == "" or leaf_id == "_direct" or leaf_id == "_blackhole" then
		return { degraded = false, mode = context_mode }
	end

	local lsec = uci_get_c(leaf_id)
	if type(lsec) ~= "table" then return nil end
	if lsec.protocol == "_urltest" then
		return { degraded = false, mode = "urltest" }
	end

	local steps = {}
	local degraded = false
	local fail_reason = ""
	local l_rmk = get_node_remarks(lsec) or lsec.remarks or leaf_id
	local main_st, main_ms, main_err = get_node_passive_health(leaf_id)

	local cp = tostring(lsec.chain_proxy or "")
	if cp == "1" and lsec.preproxy_node and lsec.preproxy_node ~= "" then
		local pre_id = lsec.preproxy_node
		local psec = uci_get_c(pre_id)
		local p_rmk = (psec and (get_node_remarks(psec) or psec.remarks)) or pre_id
		local pre_st, pre_ms, pre_err = get_node_passive_health(pre_id)
		steps[#steps + 1] = { role = "unblocker", id = pre_id, remark = p_rmk, state = pre_st, ms = pre_ms, err = pre_err }
		local eff_main_st = (pre_st == "failed") and "blocked" or main_st
		steps[#steps + 1] = { role = "main", id = leaf_id, remark = l_rmk, state = eff_main_st, ms = main_ms, err = main_err, is_final = true }
		if pre_st == "failed" then
			degraded = true
			fail_reason = i18n.translatef("Preproxy hop '%s' is unreachable", p_rmk)
		elseif main_st == "failed" then
			degraded = true
			fail_reason = i18n.translatef("Exit node '%s' timed out", l_rmk)
		end
	elseif cp == "2" and lsec.to_node and lsec.to_node ~= "" then
		local to_id = lsec.to_node
		local tsec = uci_get_c(to_id)
		local t_rmk = (tsec and (get_node_remarks(tsec) or tsec.remarks)) or to_id
		local to_st, to_ms, to_err = get_node_passive_health(to_id)
		steps[#steps + 1] = { role = "main", id = leaf_id, remark = l_rmk, state = main_st, ms = main_ms, err = main_err }
		local eff_to_st = (main_st == "failed") and "blocked" or to_st
		steps[#steps + 1] = { role = "landing", id = to_id, remark = t_rmk, state = eff_to_st, ms = to_ms, err = to_err, is_final = true }
		if main_st == "failed" then
			degraded = true
			fail_reason = i18n.translatef("Front node '%s' timed out", l_rmk)
		elseif to_st == "failed" then
			degraded = true
			fail_reason = i18n.translatef("Landing shield '%s' timed out", t_rmk)
		end
	else
		steps[#steps + 1] = { role = "main", id = leaf_id, remark = l_rmk, state = main_st, ms = main_ms, err = main_err, is_final = true }
		if main_st == "failed" then
			degraded = true
			fail_reason = i18n.translatef("Current outbound '%s' failed recent connectivity probe", l_rmk)
		end
	end

	local fastest_alt = nil
	if degraded then
		uci_foreach_c("nodes", function(nd)
			local nid = nd[".name"]
			if nid and nid ~= leaf_id and not tostring(nd.protocol or ""):find("^_") and has_valid_node_endpoint(nd) then
				local rmk = nd.remarks or nid
				if not is_failover_info_node(rmk) then
					local st, ms = get_node_passive_health(nid)
					if st == "ok" and ms and ms > 0 then
						if not fastest_alt or ms < fastest_alt.ms then
							fastest_alt = {
								id = nid,
								remark = rmk,
								ms = ms,
							}
						end
					end
				end
			end
		end)
	end

	return {
		degraded = degraded,
		mode = context_mode,
		shunt_id = shunt_id,
		active_id = leaf_id,
		reason = fail_reason,
		steps = steps,
		fastest_alt = fastest_alt,
	}
end

-- Shared zero-disconnect physical WAN direct Sing-Box harness (routing_mark = 255 bypasses KWL_OUTPUT & TUN)
function run_underlay_direct_harness(worker_fn)
	local sb_bin = finded_com("sing-box")
	if not sb_bin or sb_bin == "" then
		return nil, "missing_singbox"
	end
	local work_dir = "/tmp/kwl_wan_" .. tostring(nixio.getpid() or "0") .. "_" .. gen_random_char(5)
	fs.mkdirr(work_dir)
	local port = get_new_port(48800 + ((tonumber(nixio.getpid()) or 0) % 400))
	local cfg = {
		log = { disabled = true },
		dns = {
			servers = { { type = "local", tag = "direct", prefer_go = true } },
		},
		inbounds = {
			{ type = "mixed", tag = "wan-in", listen = "127.0.0.1", listen_port = port },
		},
		outbounds = {
			{ type = "direct", tag = "direct-wan", routing_mark = 255 },
		},
		route = {
			final = "direct-wan",
			default_domain_resolver = { server = "direct" },
		},
	}
	local cfg_f = work_dir .. "/wan.json"
	local pid_f = work_dir .. "/wan.pid"
	fs.writefile(cfg_f, jsonc.stringify(cfg) or "{}")
	sys.call(string.format("(%s run --disable-color -c %s >/dev/null 2>&1 & echo $! > %s)", util.shellquote(sb_bin), util.shellquote(cfg_f), util.shellquote(pid_f)))
	local sb_pid = tonumber(trim(fs.readfile(pid_f) or ""))
	for _ = 1, 20 do
		local s = nixio.socket("inet", "stream")
		if s then
			s:setopt("socket", "rcvtimeo", 1)
			s:setopt("socket", "sndtimeo", 1)
			local ok_c = s:connect("127.0.0.1", port)
			s:close()
			if ok_c then break end
		end
		if nixio.nanosleep then nixio.nanosleep(0, 40000000) else sys.call("sleep 0.05 2>/dev/null || sleep 1") end
	end

	local ok_w, res_or_err = pcall(worker_fn, "127.0.0.1", port, work_dir)
	if sb_pid and sb_pid > 1 then
		sys.call("kill -9 " .. tostring(sb_pid) .. " >/dev/null 2>&1")
	end
	pcall(remove, work_dir)
	if not ok_w then return nil, tostring(res_or_err) end
	return res_or_err, nil
end

-- Pure-Lua RFC 9000 §6/§14.1 QUIC UDP 443 1200-byte GREASE-version probe over SOCKS5 UDP ASSOCIATE
-- Uses non-DNS overseas Cloudflare HTTP/3 Anycast edges (same AS13335 network as www.cloudflare.com TCP 443 probe) to avoid GFW IP-level blackholing of 1.1.1.1 / 8.8.8.8 DNS IPs.
function probe_socks5_quic_udp443(socks_host, socks_port, timeout_ms)
	local stun = require "luci.kwall.stun_probe"
	local wait_ms = math.max(400, tonumber(timeout_ms) or 1400)
	local tcp = nixio.socket("inet", "stream")
	if not tcp then return { ok = false, error = "socket_err" } end
	local sec = math.max(1, math.ceil(wait_ms / 1000))
	tcp:setopt("socket", "rcvtimeo", sec)
	tcp:setopt("socket", "sndtimeo", sec)
	if not tcp:connect(socks_host, tonumber(socks_port)) then
		tcp:close()
		return { ok = false, error = "connect_failed" }
	end
	tcp:send(string.char(0x05, 0x01, 0x00))
	local h = tcp:recv(2)
	if not h or #h < 2 or h:byte(2) ~= 0x00 then
		tcp:close()
		return { ok = false, error = "auth_failed" }
	end
	tcp:send(string.char(0x05, 0x03, 0x00, 0x01, 0, 0, 0, 0, 0, 0))
	local rep = tcp:recv(10)
	if not rep or #rep < 10 or rep:byte(2) ~= 0x00 or rep:byte(4) ~= 0x01 then
		tcp:close()
		return { ok = false, error = "udp_assoc_unsupported" }
	end
	local r_ip = string.format("%d.%d.%d.%d", rep:byte(5), rep:byte(6), rep:byte(7), rep:byte(8))
	if r_ip == "0.0.0.0" then r_ip = socks_host end
	local r_port = rep:byte(9) * 256 + rep:byte(10)

	local udp = nixio.socket("inet", "dgram")
	if not udp then
		tcp:close()
		return { ok = false, error = "udp_socket_err" }
	end
	pcall(function() udp:setblocking(false) end)
	pcall(function() udp:bind("0.0.0.0", 0) end)

	local dcid = string.char(0x4b, 0x57, 0x4c, 0x51, math.random(0, 255), math.random(0, 255), math.random(0, 255), math.random(0, 255))
	-- Long header (0xc0) + Reserved Version (0x1a2a3a4a) + DCID len (8) + DCID + SCID len (0) + 1185 zero padding = 1200 bytes (RFC 9000 §14.1 minimum Initial datagram)
	local quic_pkt = string.char(0xc0, 0x1a, 0x2a, 0x3a, 0x4a, 0x08) .. dcid .. string.char(0x00) .. string.rep("\0", 1185)
	local targets = { "104.16.132.229", "172.64.155.209", "104.16.133.229" }
	local function send_probes()
		for _, dst in ipairs(targets) do
			local wrapped = stun.wrap_socks5_udp(dst, 443, quic_pkt)
			if wrapped then
				pcall(function() udp:sendto(wrapped, r_ip, r_port) end)
			end
		end
	end

	local t0 = read_monotonic_ms()
	local deadline = t0 + wait_ms
	local poll_in = nixio.poll_flags and nixio.poll_flags("in") or nil
	send_probes()

	local got_ok = false
	local rtt_ms = nil
	local resent = false

	while not got_ok do
		local now_ms = read_monotonic_ms()
		local rem = deadline - now_ms
		if rem <= 0 then break end
		if not resent and (now_ms - t0) >= math.floor(wait_ms * 0.45) then
			resent = true
			send_probes()
		end
		if poll_in and nixio.poll then
			pcall(nixio.poll, { { fd = udp, events = poll_in } }, math.min(rem, 120))
		elseif nixio.nanosleep then
			nixio.nanosleep(0, 30000000)
		end
		while true do
			local dgram = udp:recvfrom(2048)
			if not dgram then break end
			if #dgram > 14 then
				local payload = stun.unwrap_socks5_udp(dgram)
				-- QUIC Long Header bit (0x80) and Version Negotiation (0x00000000) or Server Initial
				if payload and #payload >= 7 and payload:byte(1) >= 128 then
					got_ok = true
					rtt_ms = math.max(1, read_monotonic_ms() - t0)
					break
				end
			end
		end
	end

	pcall(function() udp:close() end)
	pcall(function() tcp:close() end)
	if got_ok then
		return { ok = true, ms = rtt_ms }
	end
	return { ok = false, reason = "quic_udp443_blocked" }
end


-- [[ r53: Surfboard-Inspired Zero-Side-Effect Helpers (Top 3, Top 5, Top 7, Top 8A/8B) ]]

MODE_OVERRIDE_FILE = CACHE_PATH .. "/mode_override.json"
CLOCK_SKEW_CACHE_FILE = CACHE_PATH .. "/clock_skew.json"
PCAP_STATE_FILE = TMP_PATH .. "/pcap_capture.json"
PCAP_OUTPUT_FILE = TMP_PATH .. "/kwall_diag_capture.pcap"

function read_mode_override()
	local f = MODE_OVERRIDE_FILE
	if not fs.access(f) then
		f = TMP_PATH .. "/mode_override.json"
		if not fs.access(f) then
			return { active = false }
		end
	end
	local ok, tbl = pcall(jsonc.parse, fs.readfile(f) or "")
	if not ok or type(tbl) ~= "table" or type(tbl.mode) ~= "string" or tbl.mode == "" then
		pcall(fs.remove, MODE_OVERRIDE_FILE)
		return { active = false }
	end
	local m = tbl.mode
	if m ~= "global" and m ~= "chnroute" and m ~= "gfwlist" and m ~= "direct" then
		pcall(fs.remove, MODE_OVERRIDE_FILE)
		return { active = false }
	end
	return {
		active = true,
		mode = m,
		leaf_node = tostring(tbl.leaf_node or ""),
		saved_node = tostring(tbl.saved_node or ""),
		ts = tonumber(tbl.ts) or 0,
	}
end

function resolve_primary_leaf_proxy_node(cur_node_id)
	local nid = trim(tostring(cur_node_id or uci_get_c("@global[0]", "node") or ""))
	if nid ~= "" then
		local nsec = uci_get_c(nid)
		if nsec and nsec.protocol == "_shunt" then
			local def = trim(tostring(nsec.default_node or ""))
			if def ~= "" and def ~= "_direct" and def ~= "_blackhole" and uci_get_c(def) then
				return def
			end
			local ok_su, su = pcall(require, "luci.kwall.util_simple_shunt")
			if ok_su and su and su.get_effective_default_node then
				local ed = su.get_effective_default_node(nsec)
				if ed and ed ~= "" and ed ~= "_direct" and ed ~= "_blackhole" and uci_get_c(ed) then
					return ed
				end
			end
			if ok_su and su and su.get_first_proxy_node_id then
				local fp = su.get_first_proxy_node_id()
				if fp and fp ~= "" then return fp end
			end
		elseif nsec then
			return nid
		end
	end
	local fallback_id = ""
	uci:foreach(c_config, "nodes", function(s)
		if s[".name"] and not tostring(s.protocol or ""):find("^_") then
			fallback_id = s[".name"]
			return false
		end
	end)
	return fallback_id
end

function set_mode_override(mode_key)
	local m = trim(tostring(mode_key or "")):lower()
	if m == "" or m == "restore" or m == "off" then
		local had = (fs.access(MODE_OVERRIDE_FILE) or fs.access(TMP_PATH .. "/mode_override.json")) and true or false
		pcall(fs.remove, MODE_OVERRIDE_FILE)
		pcall(fs.remove, TMP_PATH .. "/mode_override.json")
		return { ok = true, active = false, restored = had }
	end
	if m ~= "global" and m ~= "chnroute" and m ~= "gfwlist" and m ~= "direct" then
		return { ok = false, message = "Invalid routing mode override: " .. tostring(m) }
	end
	local cur_gnode = tostring(uci_get_c("@global[0]", "node") or "")
	local leaf = ""
	if m ~= "direct" then
		leaf = resolve_primary_leaf_proxy_node(cur_gnode)
		if leaf == "" then
			return { ok = false, message = i18n.translate("No usable proxy node available to switch routing mode.") }
		end
	end
	fs.mkdirr(CACHE_PATH)
	pcall(fs.remove, TMP_PATH .. "/mode_override.json")
	local payload = jsonc.stringify({
		mode = m,
		leaf_node = leaf,
		saved_node = cur_gnode,
		ts = os.time() or 0,
	})
	fs.writefile(MODE_OVERRIDE_FILE, payload or "{}")
	return {
		ok = true,
		active = true,
		mode = m,
		leaf_node = leaf,
		saved_node = cur_gnode,
	}
end

function is_node_udp_unsupported(node)
	if type(node) ~= "table" then return false end
	local proto = tostring(node.protocol or ""):lower()
	if proto:find("^_") then return false end
	if proto == "http" then return true end
	if tostring(node.udp_disabled or "") == "1" or tostring(node.udp_relay or "") == "0" then
		return true
	end
	return false
end

local _MONTH_MAP = {
	jan = 1, feb = 2, mar = 3, apr = 4, may = 5, jun = 6,
	jul = 7, aug = 8, sep = 9, oct = 10, nov = 11, dec = 12,
}

-- Convert UTC Y/M/D H:M:S to Unix epoch seconds cleanly in pure Lua without timezone pollution
function parse_http_date_utc(hdr_blob)
	if type(hdr_blob) ~= "string" or hdr_blob == "" then return nil end
	local d_str = hdr_blob:match("[Dd][Aa][Tt][Ee]%s*:%s*([^\r\n]+)") or hdr_blob
	local day_s, mon_s, yr_s, hh_s, mm_s, ss_s = d_str:match("(%d%d?)%s+(%a%a%a)%s+(%d%d%d%d)%s+(%d%d):(%d%d):(%d%d)")
	if not day_s then return nil end
	local mon = _MONTH_MAP[mon_s:lower()]
	local yr = tonumber(yr_s)
	local day = tonumber(day_s)
	local hh = tonumber(hh_s)
	local mm = tonumber(mm_s)
	local ss = tonumber(ss_s)
	if not (mon and yr and day and hh and mm and ss) or yr < 2020 or yr > 2100 then return nil end
	-- Howard Hinnant civil-from-days formula (exact UTC epoch seconds)
	local y = yr - ((mon <= 2) and 1 or 0)
	local era = math.floor((y >= 0 and y or (y - 399)) / 400)
	local yoe = y - era * 400
	local mp = mon + ((mon > 2) and -3 or 9)
	local doy = math.floor((153 * mp + 2) / 5) + day - 1
	local doe = yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy
	local days = era * 146097 + doe - 719468
	return days * 86400 + hh * 3600 + mm * 60 + ss
end

function check_system_clock_skew(allow_net_probe)
	local local_ts = os.time() or 0
	-- Instant 0-network check: router without RTC battery reset before 2025-01-01 (1735689600)
	if local_ts > 0 and local_ts < 1735689600 then
		return {
			skewed = true,
			skew_sec = 1735689600 - local_ts,
			local_ts = local_ts,
			source = "rtc_uninitialized",
		}
	end
	if fs.access(CLOCK_SKEW_CACHE_FILE) then
		local ok, cached = pcall(jsonc.parse, fs.readfile(CLOCK_SKEW_CACHE_FILE) or "")
		if ok and type(cached) == "table" and tonumber(cached.checked_at) then
			local age = local_ts - tonumber(cached.checked_at)
			if age >= 0 and age <= 600 and not allow_net_probe then
				return cached
			end
			if age >= 0 and age <= 60 then
				return cached
			end
		end
	end
	if not allow_net_probe then
		return { skewed = false, skew_sec = 0, local_ts = local_ts }
	end
	-- Must probe plaintext HTTP (NOT HTTPS!) because clock skew breaks TLS handshake itself!
	local endpoints = {
		"http://connect.rom.miui.com/generate_204",
		"http://www.gstatic.cn/generate_204",
		"http://connectivitycheck.platform.hicloud.com/generate_204",
	}
	local remote_ts = nil
	local used_ep = nil
	for _, ep in ipairs(endpoints) do
		local hdr = sys.exec("curl -sI --connect-timeout 2 --max-time 3 " .. util.shellquote(ep) .. " 2>/dev/null") or ""
		local rts = parse_http_date_utc(hdr)
		if rts and rts >= 1735689600 then
			remote_ts = rts
			used_ep = ep
			break
		end
	end
	local now_after = os.time() or local_ts
	local res
	if remote_ts then
		local diff = math.abs(now_after - remote_ts)
		res = {
			skewed = (diff > 90),
			skew_sec = diff,
			signed_offset = now_after - remote_ts,
			local_ts = now_after,
			remote_ts = remote_ts,
			source = used_ep,
			checked_at = now_after,
		}
	else
		res = {
			skewed = false,
			skew_sec = 0,
			local_ts = now_after,
			checked_at = now_after,
		}
	end
	fs.mkdirr(CACHE_PATH)
	fs.writefile(CLOCK_SKEW_CACHE_FILE, jsonc.stringify(res) or "{}")
	return res
end

function sync_system_clock_direct()
	-- 1. Try OpenWrt native busybox ntpd (quick one-shot) against domestic & global NTP servers
	local ntpd_bin = fs.access("/usr/sbin/ntpd") and "/usr/sbin/ntpd" or (fs.access("/sbin/ntpd") and "/sbin/ntpd" or nil)
	local synced_method = nil
	if ntpd_bin then
		local ntpd_cmd = ntpd_bin .. " -q -n -p ntp.aliyun.com -p ntp.tencent.com -p time.apple.com >/dev/null 2>&1"
		local rc
		if fs.access("/usr/bin/timeout") or fs.access("/bin/timeout") then
			rc = sys.call("timeout 5 " .. ntpd_cmd)
		else
			rc = sys.call("( " .. ntpd_cmd .. " ) & _tp=$!; ( sleep 5; kill -9 $_tp 2>/dev/null ) & _wp=$!; wait $_tp 2>/dev/null; _rc=$?; kill -9 $_wp 2>/dev/null; exit $_rc")
		end
		if rc == 0 then
			synced_method = "ntp"
		end
	end
	-- 2. Fallback when ISP blocks UDP/123 or ntpd timed out: read plaintext HTTP Date header directly
	if not synced_method then
		local endpoints = {
			"http://connect.rom.miui.com/generate_204",
			"http://www.gstatic.cn/generate_204",
			"http://connectivitycheck.platform.hicloud.com/generate_204",
		}
		for _, ep in ipairs(endpoints) do
			local hdr = sys.exec("curl -sI --connect-timeout 2 --max-time 3 " .. util.shellquote(ep) .. " 2>/dev/null") or ""
			local rts = parse_http_date_utc(hdr)
			if rts and rts >= 1735689600 then
				if sys.call(string.format("date -u -s '@%d' >/dev/null 2>&1", rts)) == 0 then
					synced_method = "http_date"
					break
				end
			end
		end
	end
	pcall(fs.remove, CLOCK_SKEW_CACHE_FILE)
	if synced_method then
		pcall(fs.writefile, "/var/run/ntpd.synced", tostring(os.time() or 0))
		return {
			ok = true,
			method = synced_method,
			now_ts = os.time() or 0,
			now_str = os.date("%Y-%m-%d %H:%M:%S"),
		}
	end
	return {
		ok = false,
		message = i18n.translate("Direct time synchronization failed; please check physical WAN connectivity."),
	}
end

local _BUILTIN_SPECIAL_NODE_TARGETS = {
	[""] = true,
	["nil"] = true,
	["default"] = true,
	["_default"] = true,
	["_direct"] = true,
	["_blackhole"] = true,
	["_ai_sticky"] = true,
	["socks_failover"] = true,
}

local function _is_valid_node_ref(id, valid_nodes_map, valid_socks_map)
	local s = trim(tostring(id or ""))
	if _BUILTIN_SPECIAL_NODE_TARGETS[s] then return true end
	if s:find("^_auto_") then return true end
	if valid_nodes_map and valid_nodes_map[s] == true then return true end
	if valid_socks_map and valid_socks_map[s] == true then return true end
	return false
end

function scan_dangling_node_references()
	local valid_nodes = {}
	local valid_socks = {}
	local usable_candidates = {}
	local cur = uci
	cur:foreach(c_config, "nodes", function(s)
		local id = s[".name"]
		if id and id ~= "" then
			valid_nodes[id] = true
			if not tostring(s.protocol or ""):find("^_") then
				usable_candidates[#usable_candidates + 1] = {
					id = id,
					remarks = tostring(s.remarks or id),
					group = tostring(s.group or ""),
				}
			end
		end
	end)
	cur:foreach(c_config, "socks", function(sk)
		local skid = sk[".name"]
		if skid and skid ~= "" then
			valid_socks[skid] = true
		end
	end)

	local items = {}
	local function push(scope, sec_id, sec_label, field, bad_id)
		items[#items + 1] = {
			scope = scope,
			section = sec_id,
			label = sec_label,
			field = field,
			dangling_id = bad_id,
		}
	end

	-- 1. Global active node, UDP node, failover backup pool & Simple Shunt fields
	local g_node = trim(tostring(uci_get_c("@global[0]", "node") or ""))
	if g_node ~= "" and not _is_valid_node_ref(g_node, valid_nodes, valid_socks) then
		push("global", "@global[0]", i18n.translate("Global Active Node"), "node", g_node)
	end
	local u_node = trim(tostring(uci_get_c("@global[0]", "udp_node") or ""))
	if u_node ~= "" and u_node ~= "nil" and u_node ~= "tcp" and not _is_valid_node_ref(u_node, valid_nodes, valid_socks) then
		push("global_opt", "@global[0]", i18n.translate("UDP Node"), "udp_node", u_node)
	end
	local fo_bks = uci_get_c("@global[0]", "failover_backup_nodes")
	local fo_arr = type(fo_bks) == "table" and fo_bks or (type(fo_bks) == "string" and { fo_bks } or {})
	for _, bkid in ipairs(fo_arr) do
		local bkt = trim(tostring(bkid or ""))
		if bkt ~= "" and not _is_valid_node_ref(bkt, valid_nodes) then
			push("failover_list", "@global[0]", i18n.translate("Smart Optimal"), "failover_backup_nodes", bkt)
		end
	end

	cur:foreach(c_config, "nodes", function(s)
		local sid = s[".name"] or ""
		local rmk = tostring(s.remarks or sid)
		if s.protocol == "_shunt" then
			local def_n = trim(tostring(s.default_node or ""))
			if def_n ~= "" and not _is_valid_node_ref(def_n, valid_nodes, valid_socks) then
				push("shunt_default", sid, rmk .. " (" .. i18n.translate("Default Outbound") .. ")", "default_node", def_n)
			end
			for _, optk in ipairs({ "default_proxy_tag", "ruleset_download_detour" }) do
				local ov = trim(tostring(s[optk] or ""))
				if ov ~= "" and not _is_valid_node_ref(ov, valid_nodes, valid_socks) then
					push("node_opt", sid, rmk, optk, ov)
				end
			end
			local dfbs = type(s.default_fallback_nodes) == "table" and s.default_fallback_nodes or (type(s.default_fallback_nodes) == "string" and { s.default_fallback_nodes } or {})
			for _, fbid in ipairs(dfbs) do
				local fbt = trim(tostring(fbid or ""))
				if fbt ~= "" and not _is_valid_node_ref(fbt, valid_nodes, valid_socks) then
					push("shunt_rule_list", sid, rmk, "default_fallback_nodes", fbt)
				end
			end
		elseif s.protocol == "_urltest" then
			local utl = type(s.urltest_node) == "table" and s.urltest_node or (type(s.urltest_node) == "string" and { s.urltest_node } or {})
			for _, uid in ipairs(utl) do
				local ut = trim(tostring(uid or ""))
				if ut ~= "" and not _is_valid_node_ref(ut, valid_nodes, valid_socks) then
					push("shunt_rule_list", sid, rmk, "urltest_node", ut)
				end
			end
		else
			if s.chain_proxy == "1" then
				local pre = trim(tostring(s.preproxy_node or ""))
				if pre ~= "" and not _is_valid_node_ref(pre, valid_nodes, valid_socks) then
					push("node_chain", sid, rmk, "preproxy_node", pre)
				end
			elseif s.chain_proxy == "2" then
				local ton = trim(tostring(s.to_node or ""))
				if ton ~= "" and not _is_valid_node_ref(ton, valid_nodes, valid_socks) then
					push("node_chain", sid, rmk, "to_node", ton)
				end
			end
		end
	end)

	-- 2. Simple Shunt rules (`node`, `proxy_tag`, `fallback_nodes`)
	cur:foreach(c_config, "simple_shunt_rule", function(r)
		local rid = r[".name"] or ""
		local rmk = tostring(r.remarks or rid)
		local rn = trim(tostring(r.node or ""))
		if rn ~= "" and not _is_valid_node_ref(rn, valid_nodes, valid_socks) then
			push("shunt_rule", rid, rmk, "node", rn)
		end
		local rp = trim(tostring(r.proxy_tag or ""))
		if rp ~= "" and not _is_valid_node_ref(rp, valid_nodes, valid_socks) then
			push("shunt_rule", rid, rmk, "proxy_tag", rp)
		end
		local fbs = type(r.fallback_nodes) == "table" and r.fallback_nodes or (type(r.fallback_nodes) == "string" and { r.fallback_nodes } or {})
		for _, fbid in ipairs(fbs) do
			local fbs_t = trim(tostring(fbid or ""))
			if fbs_t ~= "" and not _is_valid_node_ref(fbs_t, valid_nodes, valid_socks) then
				push("shunt_rule_list", rid, rmk, "fallback_nodes", fbs_t)
			end
		end
	end)

	-- 3. Local Socks, LAN ACL & Subscription chain detours
	cur:foreach(c_config, "socks", function(sk)
		local skid = sk[".name"] or ""
		local slbl = "Socks :" .. tostring(sk.port or skid)
		local sn = trim(tostring(sk.node or ""))
		if sn ~= "" and sn ~= "default" and not _is_valid_node_ref(sn, valid_nodes) then
			push("socks_node", skid, slbl, "node", sn)
		end
		local sbks = type(sk.autoswitch_backup_node) == "table" and sk.autoswitch_backup_node or (type(sk.autoswitch_backup_node) == "string" and { sk.autoswitch_backup_node } or {})
		for _, sbk in ipairs(sbks) do
			local sbkt = trim(tostring(sbk or ""))
			if sbkt ~= "" and not _is_valid_node_ref(sbkt, valid_nodes) then
				push("shunt_rule_list", skid, slbl, "autoswitch_backup_node", sbkt)
			end
		end
	end)
	cur:foreach(c_config, "lan_acl", function(la)
		local laid = la[".name"] or ""
		local ln = trim(tostring(la.node or ""))
		if ln ~= "" and ln ~= "default" and not _is_valid_node_ref(ln, valid_nodes, valid_socks) then
			push("node_opt", laid, tostring(la.remarks or la.source or laid), "node", ln)
		end
	end)
	cur:foreach(c_config, "subscribe_list", function(sb)
		local sbid = sb[".name"] or ""
		local rmk = tostring(sb.remark or sbid)
		for _, optk in ipairs({ "preproxy_node", "to_node" }) do
			local ov = trim(tostring(sb[optk] or ""))
			if ov ~= "" and not _is_valid_node_ref(ov, valid_nodes, valid_socks) then
				push("sub_chain", sbid, rmk, optk, ov)
			end
		end
	end)

	return {
		count = #items,
		items = items,
		candidates = usable_candidates,
	}
end

function repair_dangling_node_references(replacement_id)
	local scan = scan_dangling_node_references()
	if scan.count == 0 then
		return { ok = true, repaired = 0 }
	end
	local rep = trim(tostring(replacement_id or ""))
	local valid_map = {}
	local valid_all_nodes = {}
	local valid_socks = {}
	for _, c in ipairs(scan.candidates or {}) do valid_map[c.id] = true end
	uci:foreach(c_config, "nodes", function(s) if s[".name"] then valid_all_nodes[s[".name"]] = true end end)
	uci:foreach(c_config, "socks", function(sk) if sk[".name"] then valid_socks[sk[".name"]] = true end end)
	local fallback_leaf = (rep ~= "" and valid_map[rep]) and rep or ((scan.candidates[1] and scan.candidates[1].id) or "")

	local fixed = 0
	local touched_lists = {}
	for _, it in ipairs(scan.items) do
		if it.scope == "global" then
			if fallback_leaf ~= "" then
				uci_set_c("@global[0]", "node", fallback_leaf)
				fixed = fixed + 1
			end
		elseif it.scope == "global_opt" or it.scope == "node_opt" then
			uci_del_c(it.section, it.field)
			fixed = fixed + 1
		elseif it.scope == "socks_node" then
			uci_set_c(it.section, "node", "default")
			fixed = fixed + 1
		elseif it.scope == "sub_chain" then
			uci_del_c(it.section, "chain_proxy")
			uci_del_c(it.section, it.field)
			fixed = fixed + 1
		elseif it.scope == "shunt_default" then
			uci_set_c(it.section, "default_node", (fallback_leaf ~= "") and fallback_leaf or "_direct")
			fixed = fixed + 1
		elseif it.scope == "node_chain" then
			uci_del_c(it.section, "chain_proxy")
			uci_del_c(it.section, it.field)
			fixed = fixed + 1
		elseif it.scope == "shunt_rule" then
			if it.field == "node" then
				uci_set_c(it.section, "node", (rep ~= "" and valid_map[rep]) and rep or "_default")
			else
				uci_del_c(it.section, it.field)
			end
			fixed = fixed + 1
		elseif it.scope == "shunt_rule_list" or it.scope == "failover_list" then
			local lkey = it.section .. ":" .. it.field
			if not touched_lists[lkey] then
				touched_lists[lkey] = true
				local raw_l = uci_get_c(it.section, it.field)
				local arr = type(raw_l) == "table" and raw_l or (type(raw_l) == "string" and { raw_l } or {})
				local kept = {}
				for _, v in ipairs(arr) do
					local vt = trim(tostring(v or ""))
					local allow_socks = (it.scope == "shunt_rule_list" and it.field ~= "autoswitch_backup_node")
					if vt ~= "" and (valid_all_nodes[vt] or (allow_socks and valid_socks[vt])) then
						kept[#kept + 1] = vt
					else
						fixed = fixed + 1
					end
				end
				if #kept > 0 then
					uci_set_c(it.section, it.field, kept)
				else
					uci_del_c(it.section, it.field)
				end
			end
		end
	end
	if fixed > 0 then
		uci_save_c(true)
	end
	return { ok = true, repaired = fixed }
end

function get_tmp_free_mb()
	local out = sys.exec("df -Pk /tmp 2>/dev/null | awk 'NR==2 {print $4}'") or ""
	local kb = tonumber(out:match("(%d+)"))
	if not kb then return 64 end
	return math.floor(kb / 1024)
end

function get_pcap_capture_capabilities(filter_ip, filter_port)
	local tcpdump_bin = nil
	for _, p in ipairs({ "/usr/sbin/tcpdump", "/usr/bin/tcpdump", "/sbin/tcpdump" }) do
		if fs.access(p) then
			tcpdump_bin = p
			break
		end
	end
	local lan_ip = trim(sys.exec("uci -q get network.lan.ipaddr 2>/dev/null") or ""):match("^([^/%s]+)") or "192.168.1.1"
	local ssh_port = tonumber(trim(sys.exec("uci -q get dropbear.@dropbear[0].Port 2>/dev/null") or "")) or 22
	if ssh_port < 1 or ssh_port > 65535 then ssh_port = 22 end

	local clean_ip = trim(tostring(filter_ip or ""))
	if clean_ip ~= "" and not datatypes.ipaddr(clean_ip) then clean_ip = "" end
	local clean_port = tonumber(filter_port)
	if clean_port and (clean_port < 1 or clean_port > 65535 or clean_port == ssh_port) then clean_port = nil end

	local bpf_parts = { "not port " .. tostring(ssh_port) }
	if clean_ip ~= "" then
		bpf_parts[#bpf_parts + 1] = "host " .. clean_ip
	end
	if clean_port then
		bpf_parts[#bpf_parts + 1] = "port " .. tostring(clean_port)
	end
	local bpf_expr = table.concat(bpf_parts, " and ")
	local wireshark_remote_cmd = string.format("tcpdump -U -i any -s 160 -w - '%s'", bpf_expr)

	-- Auto-burn stale pcap older than 300s
	if fs.access(PCAP_OUTPUT_FILE) then
		local mt = tonumber(fs.stat(PCAP_OUTPUT_FILE, "mtime") or 0) or 0
		local now_ts = os.time() or 0
		if mt > 0 and now_ts > mt and (now_ts - mt) > 300 then
			pcall(fs.remove, PCAP_OUTPUT_FILE)
			pcall(fs.remove, PCAP_STATE_FILE)
		end
	end

	local st = { running = false, ready = false, bytes = 0 }
	if fs.access(PCAP_STATE_FILE) then
		local ok, tbl = pcall(jsonc.parse, fs.readfile(PCAP_STATE_FILE) or "")
		if ok and type(tbl) == "table" then
			local pid = tostring(tbl.pid or "")
			if pid:match("^%d+$") and fs.access("/proc/" .. pid) then
				st.running = true
				st.left_sec = math.max(0, (tonumber(tbl.until_ts) or 0) - (os.time() or 0))
			end
			st.bpf = tbl.bpf
		end
	end
	if fs.access(PCAP_OUTPUT_FILE) then
		local sz = tonumber(fs.stat(PCAP_OUTPUT_FILE, "size") or 0) or 0
		if sz >= 24 then
			st.ready = (not st.running)
			st.bytes = sz
		end
	end

	return {
		has_tcpdump = (tcpdump_bin ~= nil),
		tcpdump_bin = tcpdump_bin,
		lan_ip = lan_ip,
		ssh_port = ssh_port,
		tmp_free_mb = get_tmp_free_mb(),
		bpf = bpf_expr,
		wireshark_cmd = wireshark_remote_cmd,
		state = st,
	}
end

function start_controlled_pcap_capture(filter_ip, filter_port, duration_sec)
	local cap = get_pcap_capture_capabilities(filter_ip, filter_port)
	if not cap.has_tcpdump or not cap.tcpdump_bin then
		return { ok = false, message = i18n.translate("tcpdump is not installed on this router; use the Wireshark SSH guide or install tcpdump-mini.") }
	end
	-- Fuse 1: /tmp free RAM >= 16 MB
	if cap.tmp_free_mb < 16 then
		return { ok = false, message = i18n.translate("Insufficient /tmp free RAM (< 16 MB); micro-capture refused to protect router stability.") }
	end
	if cap.state and cap.state.running then
		return { ok = true, already_running = true, state = cap.state }
	end
	pcall(fs.remove, PCAP_OUTPUT_FILE)
	pcall(fs.remove, PCAP_STATE_FILE)
	fs.mkdirr(TMP_PATH)

	local dur = math.min(15, math.max(3, tonumber(duration_sec) or 12))
	local now_ts = os.time() or 0
	-- Fuse 2 & 3: `-s 160 -c 1500` (~250KB headers-only, hard < 2MB) + `timeout <dur>` watchdog
	local has_to = (fs.access("/usr/bin/timeout") or fs.access("/bin/timeout"))
	local inner_cap = string.format("%s -n -i any -s 160 -c 1500 -w %s %s >/dev/null 2>&1",
		util.shellquote(cap.tcpdump_bin),
		util.shellquote(PCAP_OUTPUT_FILE),
		util.shellquote(cap.bpf)
	)
	local cmd = has_to
		and string.format("(timeout %d %s) </dev/null >/dev/null 2>&1 & echo $!", dur, inner_cap)
		or string.format("( %s & _tp=$!; ( sleep %d; kill -9 $_tp 2>/dev/null ) >/dev/null 2>&1 & wait $_tp 2>/dev/null ) </dev/null >/dev/null 2>&1 & echo $!", inner_cap, dur)
	local pid_s = trim(sys.exec(cmd) or ""):match("(%d+)%s*$") or ""
	fs.writefile(PCAP_STATE_FILE, jsonc.stringify({
		pid = pid_s,
		started_ts = now_ts,
		until_ts = now_ts + dur,
		bpf = cap.bpf,
	}) or "{}")
	return {
		ok = true,
		pid = pid_s,
		duration = dur,
		bpf = cap.bpf,
	}
end

function stop_or_burn_pcap_capture(burn_file)
	if fs.access(PCAP_STATE_FILE) then
		local ok, tbl = pcall(jsonc.parse, fs.readfile(PCAP_STATE_FILE) or "")
		if ok and type(tbl) == "table" then
			local pid = tostring(tbl.pid or "")
			if pid:match("^%d+$") and fs.access("/proc/" .. pid .. "/cmdline") then
				local cmdl = fs.readfile("/proc/" .. pid .. "/cmdline") or ""
				if cmdl:find("tcpdump", 1, true) then
					sys.call("kill " .. pid .. " >/dev/null 2>&1")
				end
			end
		end
	end
	if burn_file then
		pcall(fs.remove, PCAP_OUTPUT_FILE)
		pcall(fs.remove, PCAP_STATE_FILE)
	end
	return get_pcap_capture_capabilities()
end




-- =====================================================================
-- r54 Throne Golden Package Helpers:
--   1) 32KB Silent Stall Detector + Physical WAN Outage Guard
--   2) 12-Seed Rate-Limited WARP/MASQUE Clean Endpoint Prober
--   3) Multi-Format Canonical Quick-Rule Normalizer
--   4) Sing-Box Custom Outbound Semantic Schema Validator
-- =====================================================================

STALL_CACHE_FILE = CACHE_PATH .. "/stall_cache.json"
SUB_DIFF_FILE = CACHE_PATH .. "/sub_diff.json"

function read_stall_cache()
	local f = STALL_CACHE_FILE
	if not fs.access(f) then
		f = TMP_PATH .. "/stall_cache.json"
		if not fs.access(f) then return {} end
	end
	local ok, tbl = pcall(jsonc.parse, fs.readfile(f) or "")
	return (ok and type(tbl) == "table") and tbl or {}
end

function write_stall_cache(tbl)
	if type(tbl) ~= "table" then return false end
	fs.mkdirr(CACHE_PATH)
	local tmp_f = STALL_CACHE_FILE .. ".tmp." .. tostring(nixio.getpid() or "0")
	fs.writefile(tmp_f, jsonc.stringify(tbl) or "{}")
	os.rename(tmp_f, STALL_CACHE_FILE)
	pcall(function()
		local dcache = read_delays_cache()
		local now = os.time() or 0
		local supd = {}
		for nid, st in pairs(tbl) do
			if type(st) == "table" and (now - (tonumber(st.ts) or 0)) <= 60 then
				if st.failed then
					supd[nid] = { ok = false, ms = 0, stage = "fail", ts = tonumber(st.ts) or now }
				elseif st.stalled then
					local d = dcache[nid]
					if d and d.code == "ok" and tonumber(d.ms) and tonumber(d.ms) > 0 then
						supd[nid] = { ok = true, ms = tonumber(d.ms), stage = "http", stalled = true, ts = tonumber(st.ts) or now }
					end
				end
			end
		end
		if next(supd) then sync_delays_to_smart_optimal(supd) end
	end)
	return true
end

function read_sub_diff_cache()
	local f = SUB_DIFF_FILE
	if not fs.access(f) then
		f = TMP_PATH .. "/sub_diff.json"
		if not fs.access(f) then return {} end
	end
	local ok, tbl = pcall(jsonc.parse, fs.readfile(f) or "")
	return (ok and type(tbl) == "table") and tbl or {}
end

function snapshot_wan_carrier_state()
	local dev = trim(sys.exec("ip -4 route show default 2>/dev/null | awk 'NR==1{for(i=1;i<=NF;i++) if($i==\"dev\") {print $(i+1); exit}}'") or "")
	if dev == "" or dev == "kwl-tun" then
		dev = trim(sys.exec("ubus call network.interface.wan status 2>/dev/null | jsonfilter -e '@.l3_device' 2>/dev/null") or "")
	end
	if dev == "" then
		return { dev = "", oper = "up", changes = 0 }
	end
	local oper = trim(fs.readfile("/sys/class/net/" .. dev .. "/operstate") or "up")
	local chg = tonumber(trim(fs.readfile("/sys/class/net/" .. dev .. "/carrier_changes") or "0")) or 0
	return { dev = dev, oper = oper, changes = chg }
end

function did_wan_outage_occur(snap_before, snap_after)
	if type(snap_before) ~= "table" or type(snap_after) ~= "table" then return false end
	if snap_before.dev == "" then return false end
	if snap_before.oper == "down" or snap_after.oper == "down" then return true end
	if snap_after.dev ~= "" and snap_after.dev ~= snap_before.dev then return true end
	if (tonumber(snap_after.changes) or 0) > (tonumber(snap_before.changes) or 0) then return true end
	return false
end

function run_stall_probe_batch(node_ids, opts)
	opts = opts or {}
	local clean_ids, seen = {}, {}
	for _, id in ipairs(node_ids or {}) do
		local nid = trim(tostring(id or ""))
		if nid ~= "" and not seen[nid] then
			seen[nid] = true
			clean_ids[#clean_ids + 1] = nid
		end
	end
	local max_cap = math.min(16, math.max(1, tonumber(opts.max_nodes) or 10))
	while #clean_ids > max_cap do
		table.remove(clean_ids)
	end
	if #clean_ids == 0 then
		return { ok = true, results = {}, wan_flapped = false }
	end

	local wan_t0 = snapshot_wan_carrier_state()
	local now_ts = os.time() or 0
	local primary_url = "https://speed.cloudflare.com/__down?bytes=32768"
	local secondary_url = "https://ajax.googleapis.com/ajax/libs/jquery/3.7.1/jquery.min.js"
	local min_good_bytes = 28672

	local results = {}
	local function probe_url_batch(items, work_dir, target_url, max_p)
		local out = {}
		local idx = 1
		while idx <= #items do
			local cmds = {}
			local upper = math.min(#items, idx + max_p - 1)
			for j = idx, upper do
				local it = items[j]
				local rf = work_dir .. "/st_" .. it.id .. ".txt"
				local px = string.format("socks5h://%s:%d", it.host or "127.0.0.1", tonumber(it.port))
				cmds[#cmds + 1] = string.format(
					"( /usr/bin/curl -ksL -o /dev/null --range 0-32767 -x %s --connect-timeout 3 --max-time 4 -w '%%{http_code}:%%{size_download}:%%{time_pretransfer}:%%{time_total}' %s > %s 2>/dev/null; printf ':%%s' $? >> %s ) &",
					util.shellquote(px),
					util.shellquote(target_url),
					util.shellquote(rf),
					util.shellquote(rf)
				)
			end
			cmds[#cmds + 1] = "wait"
			sys.call(table.concat(cmds, " "))
			for j = idx, upper do
				local it = items[j]
				local rf = work_dir .. "/st_" .. it.id .. ".txt"
				local raw = fs.access(rf) and (fs.readfile(rf) or "") or ""
				pcall(fs.remove, rf)
				local code, sz, pre, tot, crc = raw:match("^%s*(%d+):(%d+):([%d%.]+):([%d%.]+):?(%d*)%s*$")
				out[it.id] = {
					code = tonumber(code) or 0,
					bytes = tonumber(sz) or 0,
					pre = tonumber(pre) or 0,
					tot = tonumber(tot) or 0,
					crc = tonumber(crc) or 0,
				}
			end
			idx = upper + 1
		end
		return out
	end

	if type(run_batch_singbox_harness) == "function" then
		local h_res = run_batch_singbox_harness(clean_ids, function(ready_items, res_tbl, work_dir)
			local r1 = probe_url_batch(ready_items, work_dir, primary_url, 4)
			local suspect = {}
			for _, it in ipairs(ready_items) do
				local m1 = r1[it.id] or {}
				if m1.code >= 200 and m1.code < 400 and m1.bytes >= min_good_bytes then
					res_tbl[it.id] = {
						ok = true,
						stalled = false,
						bytes = m1.bytes,
						load_ms = math.max(1, math.floor(m1.tot * 1000 + 0.5)),
						ts = now_ts,
					}
				else
					suspect[#suspect + 1] = it
				end
			end
			if #suspect > 0 then
				local r2 = probe_url_batch(suspect, work_dir, secondary_url, 3)
				for _, it in ipairs(suspect) do
					local m1 = r1[it.id] or {}
					local m2 = r2[it.id] or {}
					if m2.code >= 200 and m2.code < 400 and m2.bytes >= min_good_bytes then
						res_tbl[it.id] = {
							ok = true,
							stalled = false,
							bytes = m2.bytes,
							load_ms = math.max(1, math.floor(m2.tot * 1000 + 0.5)),
							ts = now_ts,
						}
					else
						local answered_once = (m1.code > 0 or m2.code > 0 or m1.pre > 0 or m2.pre > 0 or m1.bytes > 0 or m2.bytes > 0)
						res_tbl[it.id] = {
							ok = false,
							stalled = answered_once and true or false,
							failed = (not answered_once) and true or false,
							bytes = math.max(m1.bytes or 0, m2.bytes or 0),
							ts = now_ts,
						}
					end
				end
			end
		end, opts)
		for nid, rec in pairs(h_res or {}) do
			results[nid] = rec
		end
	end

	local wan_t1 = snapshot_wan_carrier_state()
	local flapped = did_wan_outage_occur(wan_t0, wan_t1)
	if not flapped then
		local scache = read_stall_cache()
		for nid, rec in pairs(results) do
			scache[nid] = rec
		end
		write_stall_cache(scache)
	end
	return { ok = true, results = results, wan_flapped = flapped }
end

local WARP_SEED_ENDPOINTS = {
	{ host = "162.159.192.1", port = 2408, family = "IPv4" },
	{ host = "162.159.192.78", port = 2408, family = "IPv4" },
	{ host = "162.159.193.10", port = 2408, family = "IPv4" },
	{ host = "162.159.195.1", port = 2408, family = "IPv4" },
	{ host = "188.114.96.1", port = 2408, family = "IPv4" },
	{ host = "188.114.97.3", port = 500, family = "IPv4" },
	{ host = "188.114.98.0", port = 1701, family = "IPv4" },
	{ host = "188.114.99.224", port = 4500, family = "IPv4" },
	{ host = "2606:4700:d0::a29f:c001", port = 2408, family = "IPv6" },
	{ host = "2606:4700:d1::a29f:c101", port = 2408, family = "IPv6" },
}

local MASQUE_SEED_ENDPOINTS = {
	{ host = "162.159.198.2", port = 443, family = "IPv4" },
	{ host = "162.159.198.1", port = 443, family = "IPv4" },
	{ host = "2606:4700:103::2", port = 443, family = "IPv6" },
	{ host = "2606:4700:103::1", port = 443, family = "IPv6" },
}

function probe_warp_clean_endpoints(proto_mode)
	local is_masque = (tostring(proto_mode or ""):lower() == "masque")
	local seeds = is_masque and MASQUE_SEED_ENDPOINTS or WARP_SEED_ENDPOINTS
	local tmp_d = "/tmp/kwl_wp_" .. gen_random_char(6)
	fs.mkdirr(tmp_d)
	local idx = 1
	-- Strict concurrency <= 3 to protect home router PPPoE/conntrack table
	while idx <= #seeds do
		local cmds = {}
		local upper = math.min(#seeds, idx + 2)
		for j = idx, upper do
			local s = seeds[j]
			local rf = tmp_d .. "/e_" .. tostring(j)
			local disp_ip = (s.family == "IPv6") and ("[" .. s.host .. "]") or s.host
			if is_masque then
				cmds[#cmds + 1] = string.format(
					"( /usr/bin/curl -ksI -o /dev/null --noproxy '*' --connect-timeout 1 --max-time 2 -w '%%{time_connect}' %s > %s 2>/dev/null ) &",
					util.shellquote("https://" .. disp_ip .. ":" .. tostring(s.port) .. "/"),
					util.shellquote(rf)
				)
			else
				local ping_cmd = (s.family == "IPv6") and "ping -6" or "ping"
				cmds[#cmds + 1] = string.format(
					"( %s -c 1 -W 1 %s 2>/dev/null | sed -n 's/.*time=\\([0-9.]*\\).*/\\1/p' > %s ) &",
					ping_cmd,
					util.shellquote(s.host),
					util.shellquote(rf)
				)
			end
		end
		cmds[#cmds + 1] = "wait"
		sys.call(table.concat(cmds, " "))
		idx = upper + 1
	end

	local ranked = {}
	for j, s in ipairs(seeds) do
		local rf = tmp_d .. "/e_" .. tostring(j)
		local raw = trim(fs.readfile(rf) or "")
		pcall(fs.remove, rf)
		local num = tonumber(raw)
		if num and num > 0 then
			local ms = is_masque and math.max(1, math.floor(num * 1000 + 0.5)) or math.max(1, math.floor(num + 0.5))
			local disp_addr = (s.family == "IPv6") and ("[" .. s.host .. "]") or s.host
			ranked[#ranked + 1] = {
				address = s.host,
				display = disp_addr .. ":" .. tostring(s.port),
				port = s.port,
				family = s.family,
				rtt_ms = ms,
			}
		end
	end
	pcall(fs.rmdir, tmp_d)
	table.sort(ranked, function(a, b) return a.rtt_ms < b.rtt_ms end)
	return ranked
end

function canonicalize_quick_rule_line(raw_line, kind)
	local s = trim(tostring(raw_line or ""))
	if s == "" then return "", nil end
	if s:sub(1, 1) == "#" then return s, nil end
	if not s:find("^regexp:") and not s:find("://") then
		s = trim(s:gsub("%s+#.*$", ""))
	end
	if s == "" then return "", nil end

	-- 1) Clash rule syntax: DOMAIN-SUFFIX,foo.com[,POLICY] / IP-CIDR,1.1.1.0/24[,no-resolve]
	local c_type, c_val = s:match("^([A-Za-z0-9_%-]+)%s*,%s*([^,%s]+)")
	if c_type and c_val then
		local cu = c_type:upper()
		if cu == "DOMAIN-SUFFIX" then
			s = "domain:" .. c_val:gsub("^%.+", ""):lower()
		elseif cu == "DOMAIN" then
			s = "full:" .. c_val:lower()
		elseif cu == "DOMAIN-KEYWORD" then
			s = "keyword:" .. c_val:lower()
		elseif cu == "DOMAIN-REGEX" then
			s = "regexp:" .. c_val
		elseif cu == "GEOSITE" then
			s = "geosite:" .. c_val:lower()
		elseif cu == "IP-CIDR" or cu == "IP-CIDR6" or cu == "SRC-IP-CIDR" then
			s = c_val
		elseif cu == "GEOIP" then
			s = "geoip:" .. c_val:lower()
		end
	end

	-- 2) /etc/hosts syntax: "0.0.0.0 ads.example.com" or "127.0.0.1 foo.bar"
	local h_ip, h_dom = s:match("^([0-9%.]+)%s+([A-Za-z0-9%.%-_]+)$")
	if h_ip and h_dom and (h_ip == "0.0.0.0" or h_ip == "127.0.0.1") and datatypes.hostname(h_dom) then
		s = "full:" .. h_dom:lower()
	end

	if kind == "ip" then
		if s:find("^geoip[/:][%w!@%.%_%-]+$") then return s, nil end
		local ip_only = s
		local mask = nil
		if s:find("/", 1, true) then
			ip_only, mask = s:match("^([^/]+)/(%d+)$")
		end
		if ip_only and datatypes.ip4addr(ip_only) then
			local m = mask and tonumber(mask) or 32
			if m >= 0 and m <= 32 then
				return ip_only .. "/" .. tostring(m), nil
			end
		elseif ip_only and datatypes.ip6addr(ip_only) then
			local m = mask and tonumber(mask) or 128
			if m >= 0 and m <= 128 then
				return ip_only .. "/" .. tostring(m), nil
			end
		end
		return s, "invalid_ip_cidr"
	end

	if s:find("^regexp:.+$") or s:find("^keyword:.+$") or s:find("^geosite[/:][%w!@%.%_%-]+$") then
		return s, nil
	end
	if s:find("^rule%-set:") or s:find("^rs:") then
		return s, nil
	end
	if s:find("^%a[%w%+%-%.]*://") then
		local host = s:gsub("^%a[%w%+%-%.]*://", ""):gsub("[/%?#].*$", ""):gsub("^[^@]+@", ""):gsub(":%d+$", ""):lower()
		if datatypes.hostname(host) then
			return "full:" .. host, nil
		end
	end
	if s:find("^full:") then
		local d = trim(s:sub(6)):lower()
		if datatypes.hostname(d) then return "full:" .. d, nil end
		return s, "invalid_domain"
	end
	if s:find("^domain:") then
		local d = trim(s:sub(8)):gsub("^%*%.", ""):gsub("^%.+", ""):lower()
		if datatypes.hostname(d) then return "domain:" .. d, nil end
		return s, "invalid_domain"
	end
	local clean_d = s:gsub("^%*%.", ""):gsub("^%.+", ""):lower()
	if datatypes.hostname(clean_d) then
		return clean_d, nil
	end
	return s, "invalid_domain"
end

local RESERVED_SINGBOX_TAGS = {
	["direct"] = true, ["block"] = true, ["dns-out"] = true,
	["kwl-smart"] = true, ["kwl-live"] = true, ["kwl-spl-def"] = true,
}

local SERVER_REQUIRED_OUTBOUND_TYPES = {
	["vless"] = true, ["vmess"] = true, ["trojan"] = true, ["shadowsocks"] = true,
	["hysteria2"] = true, ["tuic"] = true, ["anytls"] = true,
	["socks"] = true, ["http"] = true, ["ssh"] = true, ["naive"] = true,
	["shadowtls"] = true,
}

function validate_custom_outbound_schema(parsed)
	if type(parsed) ~= "table" then
		return false, "invalid_json"
	end
	local ob = (parsed[1] and type(parsed[1]) == "table") and parsed[1] or parsed
	local otype = trim(tostring(ob.type or "")):lower()
	if otype == "" then
		return false, "missing_type"
	end
	local sb_tags = get_singbox_tags() or ""
	local tag_reqs = {
		ssh = "with_ssh",
		naive = "with_naive_outbound",
		tor = "with_tor",
		wireguard = "with_wireguard",
	}
	if tag_reqs[otype] and not sb_tags:find(tag_reqs[otype], 1, true) then
		return false, "unsupported_build_tag:" .. otype .. " (" .. tag_reqs[otype] .. ")"
	end
	local raw_tag = trim(tostring(ob.tag or ""))
	if raw_tag ~= "" and not raw_tag:find("{{", 1, true) and RESERVED_SINGBOX_TAGS[raw_tag:lower()] then
		return false, "reserved_tag:" .. raw_tag
	end
	if ob.server_port ~= nil then
		if type(ob.server_port) ~= "number" or math.floor(ob.server_port) ~= ob.server_port or ob.server_port < 1 or ob.server_port > 65535 then
			return false, "invalid_server_port"
		end
	end
	if SERVER_REQUIRED_OUTBOUND_TYPES[otype] then
		if type(ob.server) ~= "string" or trim(ob.server) == "" then
			return false, "missing_server"
		end
		if ob.server_port == nil and ob.server_ports == nil then
			return false, "missing_server_port"
		end
	end
	for _, subk in ipairs({ "tls", "transport", "multiplex", "uot" }) do
		if ob[subk] ~= nil and type(ob[subk]) ~= "table" then
			return false, "invalid_object_field:" .. subk
		end
	end
	return true, nil
end


-- [[ r58: Meow-Inspired Zero-Side-Effect Enhancements (Display Log Masking, Zero-Wear Logbook & PCAP Summary) ]]

LOGBOOK_RAM_FILE = "/var/run/kwall_logbook.json"
LOGBOOK_FLASH_FILE = "/etc/kwall/logbook.json"
RUN_SENTINEL_FILE = "/etc/kwall/.run_sentinel"
LOGBOOK_MAX_ENTRIES = 40

local _CRED_QUERY_KEYS = {
	token = true, access_token = true, api_key = true, apikey = true,
	key = true, password = true, passwd = true, pass = true,
	secret = true, auth = true, auth_str = true, psk = true,
	private_key = true, license = true, uuid = true,
}

function mask_log_credentials(text)
	if type(text) ~= "string" or text == "" then
		return text or ""
	end
	local s = text
	-- 1) URI userinfo credentials (e.g. vless://uuid@host, socks5://user:pass@host)
	s = s:gsub("([%w%+%-%.]+://)([^/%s@\"'<>]+)@", function(scheme, userinfo)
		local sl = scheme:lower()
		if sl == "http://" or sl == "https://" or sl == "socks://" or sl == "socks5://" or sl == "socks5h://"
			or sl == "vless://" or sl == "trojan://" or sl == "ss://" or sl == "ssr://"
			or sl == "hysteria2://" or sl == "hy2://" or sl == "tuic://" or sl == "anytls://" or sl == "wireguard://" then
			if #userinfo <= 6 then
				return scheme .. "***@"
			end
			return scheme .. userinfo:sub(1, 3) .. "***@"
		end
		return scheme .. userinfo .. "@"
	end)
	-- 2) URL query credential parameters (?token=xxx&sni=yyy -> ?token=***&sni=yyy)
	s = s:gsub("([%?&])([%w_%-]+)=([^&#%s\"'<>]+)", function(sep, k, v)
		if _CRED_QUERY_KEYS[k:lower()] then
			if #v > 8 then
				return sep .. k .. "=" .. v:sub(1, 3) .. "***"
			end
			return sep .. k .. "=***"
		end
		return sep .. k .. "=" .. v
	end)
	-- 3) Standard 8-4-4-4-12 UUIDs -> preserve outer 4 hex chars for correlation while masking core secret
	s = s:gsub("(%x%x%x%x)%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%x%x%x%x(%x%x%x%x)", "%1****-****-****-****-********%2")
	-- 4) JSON / structured log key=value / Bearer token secrets in debug dumps
	s = s:gsub('("([%w_%-]*password[%w_%-]*)"%s*:%s*")([^"]+)(")', '%1***%4')
	s = s:gsub('("([%w_%-]*secret[%w_%-]*)"%s*:%s*")([^"]+)(")', '%1***%4')
	s = s:gsub('("([%w_%-]*token[%w_%-]*)"%s*:%s*")([^"]+)(")', '%1***%4')
	s = s:gsub('("(private_key)"%s*:%s*")([^"]+)(")', '%1***%4')
	s = s:gsub('("(auth_str)"%s*:%s*")([^"]+)(")', '%1***%4')
	s = s:gsub('("(psk)"%s*:%s*")([^"]+)(")', '%1***%4')
	s = s:gsub('([%s,;%(%[])([%w_%-]+)=(["\'])([^"\']+)(%3)', function(pre, k, q, v)
		local kl = k:lower()
		if _CRED_QUERY_KEYS[kl] or kl:find("password", 1, true) or kl:find("secret", 1, true) or kl:find("token", 1, true) then
			return pre .. k .. "=" .. q .. "***" .. q
		end
		return pre .. k .. "=" .. q .. v .. q
	end)
	s = s:gsub('([%s,;%(%[])([%w_%-]+)=([^%s,;%)%]"<>]+)', function(pre, k, v)
		local kl = k:lower()
		if _CRED_QUERY_KEYS[kl] or kl:find("password", 1, true) or kl:find("secret", 1, true) or kl:find("token", 1, true) then
			if v:sub(1, 1) == '"' or v:sub(1, 1) == "'" or v == "***" or v:find("%*%*%*%*", 1, true) then
				return pre .. k .. "=" .. v
			end
			return pre .. k .. "=***"
		end
		return pre .. k .. "=" .. v
	end)
	s = s:gsub("([Bb]earer%s+)([%w%-_%.~%+/=]+)", function(p, tok)
		if #tok > 8 then return p .. tok:sub(1, 4) .. "***" end
		return p .. "***"
	end)
	return s
end

local function _acquire_logbook_lock()
	if not nixio or type(nixio.open) ~= "function" then return nil end
	fs.mkdirr("/var/lock")
	local lf = nixio.open("/var/lock/kwall_logbook.lock", "w", 600)
	if not lf then return nil end
	for _ = 1, 4 do
		if lf:lock("tlock") then
			return lf
		end
		if nixio.nanosleep then pcall(nixio.nanosleep, 0, 15000000) end
	end
	pcall(function() lf:close() end)
	return nil
end

local function _release_logbook_lock(lf)
	if lf then
		pcall(function() lf:lock("ulock") end)
		pcall(function() lf:close() end)
	end
end

local function _write_json_atomic(target_path, data_tbl)
	local raw = jsonc.stringify(data_tbl) or "[]"
	local tmp = target_path .. ".tmp." .. tostring((nixio and nixio.getpid and nixio.getpid()) or math.random(10000, 99999))
	fs.writefile(tmp, raw)
	if not os.rename(tmp, target_path) then
		pcall(fs.remove, tmp)
		fs.writefile(target_path, raw)
	end
end

local function _load_logbook_unlocked()
	fs.mkdirr("/var/run")
	if fs.access(LOGBOOK_RAM_FILE) then
		local ok, tbl = pcall(jsonc.parse, fs.readfile(LOGBOOK_RAM_FILE) or "")
		if ok and type(tbl) == "table" then
			return tbl
		end
	end
	if fs.access(LOGBOOK_FLASH_FILE) then
		local ok, tbl = pcall(jsonc.parse, fs.readfile(LOGBOOK_FLASH_FILE) or "")
		if ok and type(tbl) == "table" then
			pcall(_write_json_atomic, LOGBOOK_RAM_FILE, tbl)
			return tbl
		end
	end
	return {}
end

function read_logbook(override_uptime_sec)
	local entries = _load_logbook_unlocked()
	local warn_cnt, err_cnt, unclean_recent = 0, 0, false
	local now_ts = os.time() or 0
	local up_sec = tonumber(override_uptime_sec)
	if not up_sec and fs.access("/proc/uptime") then
		local up_raw = fs.readfile("/proc/uptime") or ""
		up_sec = tonumber(tostring(up_raw):match("^([%d%.]+)"))
	end
	local within_boot_window = (not up_sec) or (up_sec < 900)
	for _, it in ipairs(entries) do
		if type(it) == "table" then
			local lv = tostring(it.level or "info")
			local is_rec = (tonumber(it.recovered_ts) or 0) >= (tonumber(it.last_ts) or 0) and (tonumber(it.recovered_ts) or 0) > 0
			if it.kind == "engine.unclean_exit" then
				is_rec = true
			end
			if not is_rec then
				if lv == "error" then
					err_cnt = err_cnt + 1
				elseif lv == "warn" then
					warn_cnt = warn_cnt + 1
				end
			end
			if it.kind == "engine.unclean_exit" and not it.ack and within_boot_window and (now_ts - (tonumber(it.last_ts) or 0)) < 900 then
				unclean_recent = true
			end
		end
	end
	return {
		entries = entries,
		warn_count = warn_cnt,
		error_count = err_cnt,
		unclean_recent = unclean_recent,
	}
end

function record_logbook_event(kind, level, subject, msg, persist_flash)
	kind = trim(tostring(kind or "engine.event"))
	level = trim(tostring(level or "info")):lower()
	if level ~= "info" and level ~= "warn" and level ~= "error" then
		level = "info"
	end
	subject = trim(tostring(subject or ""))
	local clean_msg = trim(tostring(msg or "")):gsub("\27%[[0-9;]*m", ""):gsub("%s+", " ")
	clean_msg = mask_log_credentials(clean_msg):sub(1, 240)
	if clean_msg == "" then return false end

	local lf = _acquire_logbook_lock()
	local entries = _load_logbook_unlocked()
	local now_ts = os.time() or 0
	local folded = false

	-- Fold consecutive or active same-(kind, subject, level) failures/warnings within 24h (ADR-0014 zero-spam invariant)
	for idx = 1, math.min(#entries, 12) do
		local e = entries[idx]
		if type(e) == "table" and e.kind == kind and tostring(e.subject or "") == subject then
			if e.level == level and (idx == 1 or (level ~= "info" and (now_ts - (tonumber(e.last_ts) or 0)) <= 86400)) then
				e.count = (tonumber(e.count) or 1) + 1
				e.last_ts = now_ts
				e.msg = clean_msg
				if kind == "engine.unclean_exit" then
					e.ack = nil
					e.recovered_ts = now_ts
				end
				if idx > 1 then
					table.remove(entries, idx)
					table.insert(entries, 1, e)
				end
				folded = true
			end
			break
		end
	end

	if not folded then
		local next_id = 1
		for _, e in ipairs(entries) do
			if type(e) == "table" and tonumber(e.id) and tonumber(e.id) >= next_id then
				next_id = tonumber(e.id) + 1
			end
		end
		table.insert(entries, 1, {
			id = next_id,
			kind = kind,
			level = level,
			subject = (subject ~= "") and subject or nil,
			msg = clean_msg,
			count = 1,
			first_ts = now_ts,
			last_ts = now_ts,
			recovered_ts = (kind == "engine.unclean_exit") and now_ts or nil,
		})
	end

	while #entries > LOGBOOK_MAX_ENTRIES do
		table.remove(entries)
	end

	pcall(_write_json_atomic, LOGBOOK_RAM_FILE, entries)
	if persist_flash then
		fs.mkdirr("/etc/kwall")
		pcall(_write_json_atomic, LOGBOOK_FLASH_FILE, entries)
	end
	_release_logbook_lock(lf)
	return true
end

-- Record recovery ONLY when the latest entry for (kind, subject) was in warn/error state (ADR-0014 logbook::failing)
function record_logbook_recovery(kind, subject, msg)
	kind = trim(tostring(kind or ""))
	subject = trim(tostring(subject or ""))
	if kind == "" then return false end
	local lf = _acquire_logbook_lock()
	local entries = _load_logbook_unlocked()
	local need_rec = false
	local now_ts = os.time() or 0
	for _, e in ipairs(entries) do
		if type(e) == "table" and e.kind == kind and tostring(e.subject or "") == subject then
			if (e.level == "error" or e.level == "warn") and not e.recovered_ts then
				e.recovered_ts = now_ts
				need_rec = true
			end
			break
		end
	end
	if need_rec then
		pcall(_write_json_atomic, LOGBOOK_RAM_FILE, entries)
	end
	_release_logbook_lock(lf)
	if need_rec then
		return record_logbook_event(kind, "info", subject, msg, false)
	end
	return false
end

function sync_logbook_to_flash()
	local lf = _acquire_logbook_lock()
	if fs.access(LOGBOOK_RAM_FILE) then
		local ok, tbl = pcall(jsonc.parse, fs.readfile(LOGBOOK_RAM_FILE) or "")
		if ok and type(tbl) == "table" then
			while #tbl > LOGBOOK_MAX_ENTRIES do table.remove(tbl) end
			fs.mkdirr("/etc/kwall")
			pcall(_write_json_atomic, LOGBOOK_FLASH_FILE, tbl)
		end
	end
	_release_logbook_lock(lf)
	return true
end

function clear_logbook()
	local lf = _acquire_logbook_lock()
	pcall(fs.remove, LOGBOOK_RAM_FILE)
	pcall(fs.remove, LOGBOOK_FLASH_FILE)
	_release_logbook_lock(lf)
	return true
end

function ack_logbook_unclean()
	local lf = _acquire_logbook_lock()
	local entries = _load_logbook_unlocked()
	local changed = false
	local now_ts = os.time() or 0
	for _, it in ipairs(entries) do
		if type(it) == "table" and it.kind == "engine.unclean_exit" and not it.ack then
			it.ack = true
			it.recovered_ts = it.recovered_ts or now_ts
			changed = true
		end
	end
	if changed then
		pcall(_write_json_atomic, LOGBOOK_RAM_FILE, entries)
		if fs.access(LOGBOOK_FLASH_FILE) then
			pcall(_write_json_atomic, LOGBOOK_FLASH_FILE, entries)
		end
	end
	_release_logbook_lock(lf)
	return changed
end

function preview_pcap_packets(max_pkts)
	local lim = tonumber(max_pkts) or 50
	if lim < 1 then lim = 1 elseif lim > 80 then lim = 80 end
	if not fs.access(PCAP_OUTPUT_FILE) or (tonumber(fs.stat(PCAP_OUTPUT_FILE, "size") or 0) or 0) < 24 then
		return { ok = false, message = i18n.translate("No active capture file in /tmp RAM (expired or already burned).") }
	end
	local tcpdump_bin = finded_com("tcpdump")
	if not tcpdump_bin or tcpdump_bin == "" then
		return { ok = false, message = i18n.translate("tcpdump binary not found.") }
	end
	-- Strictly -nn (zero blocking reverse DNS/port lookup) and -c <lim> bounded read
	local cmd = string.format("%s -nn -t -c %d -r %s 2>/dev/null",
		util.shellquote(tcpdump_bin), lim, util.shellquote(PCAP_OUTPUT_FILE))
	local raw = luci.sys.exec(cmd) or ""
	local rows = {}
	for line in raw:gmatch("[^\r\n]+") do
		local s = trim(line)
		if s ~= "" then
			local tag = "PKT"
			if s:find("Flags %[R") then
				tag = "RST"
			elseif s:find("Flags %[S%.%]") then
				tag = "SYN-ACK"
			elseif s:find("Flags %[S") then
				tag = "SYN"
			elseif s:find("Flags %[F") then
				tag = "FIN"
			elseif s:find("ICMP") then
				tag = "ICMP"
			elseif s:find("%.53:") or s:find("%.53 ") or s:find("NXDomain") or s:find("ServFail") or s:find("A%?") or s:find("HTTPS%?") then
				tag = "DNS"
			elseif s:find("UDP") or s:find("quic") then
				tag = "UDP"
			end
			rows[#rows + 1] = {
				tag = tag,
				summary = mask_log_credentials(s):sub(1, 220),
			}
		end
	end
	return {
		ok = true,
		count = #rows,
		limit = lim,
		packets = rows,
	}
end
