local _ROOT_G = _G
module("luci.kwall.api", package.seeall)
appname = "kwall"
c_config = "kwall"
s_config = "kwall_server"
local com = require "luci.kwall.com"
_com = com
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
	global_forwarding = true,
	global_singbox = true,
	global_rules = true,
	global_subscribe = true,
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
						elseif sec_tbl[".type"] == "" then
							tuples[#tuples + 1] = { "remove", sec }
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
	local list = types_list or { "global", "global_other", "global_forwarding", "global_singbox" }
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
	if type(nixio) ~= "table" or type(nixio.pipe) ~= "function" or type(nixio.fork) ~= "function" then
		return 0, trim((sys and sys.exec and sys.exec(cmd)) or "")
	end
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

function base64_decoded_byte_len(raw)
	if type(raw) ~= "string" then return nil end
	local b64 = trim(raw):gsub("%-", "+"):gsub("_", "/")
	if b64 == "" or b64:find("[^A-Za-z0-9%+/=]") then return nil end
	local no_pad = b64:gsub("=+$", "")
	local pad_cnt = #b64 - #no_pad
	if pad_cnt > 2 or no_pad:find("=", 1, true) then return nil end
	local rem = #no_pad % 4
	if rem == 1 then return nil end
	if pad_cnt > 0 and ((rem + pad_cnt) ~= 4) then return nil end
	local padded = (rem > 0) and (no_pad .. string.rep("=", 4 - rem)) or no_pad
	local dec = nixio and nixio.bin and nixio.bin.b64decode(padded) or nil
	return dec and #dec or nil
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

-- 计算字符串 MD5（优先调用 nixio.crypto C 实现，缺失时按需惰性回退纯 Lua 16 位实现，零启动建表开销）
local _has_nixio_md5 = (type(nixio) == 'table' and type(nixio.crypto) == 'table' and type(nixio.crypto.hash) == 'function')
function md5_string(str)
	if type(str) ~= 'string' then return '' end
	if _has_nixio_md5 then
		local ok, digest = pcall(function()
			local h = nixio.crypto.hash('md5')
			h:update(str)
			return h:final()
		end)
		if ok and type(digest) == 'string' and #digest == 32 then return digest:lower() end
	end
	return _md5_string_pure(str)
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
	local custom_m = trim(uci_get_c("@global_other[0]", "gh_mirror") or "")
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

function is_ssrf_local_or_private_url(raw_url)
	local u = trim(tostring(raw_url or ""))
	local authority = u:match("^https?://([^/%?#]+)")
	if not authority or authority == "" then return true end
	authority = authority:gsub("^[^@]+@", "")
	local host
	if authority:sub(1, 1) == "[" then
		host = (authority:match("^%[([^%]]+)%]") or ""):lower():gsub("%.$", "")
	else
		host = (authority:match("^([^:]+)") or ""):lower():gsub("%.$", "")
	end
	if host == "" or host == "localhost" or host:match("%.lan$") or host:match("%.local$") or host:match("%.internal$") then
		return true
	end
	if host:match("^%d+$") or host:match("^0[xX][%da-fA-F]+$") then
		return true
	end
	if host == "::1" or host == "::" or host:find("^fe[89ab][%da-f]:") or host:find("^f[cd][%da-f][%da-f]:") or host:find("^::ffff:127%.") or host:find("^::ffff:10%.") or host:find("^::ffff:192%.168%.") then
		return true
	end
	local a, b, c, d = host:match("^(%d+)%.(%d+)%.(%d+)%.(%d+)$")
	a, b, c, d = tonumber(a), tonumber(b), tonumber(c), tonumber(d)
	if a and b and c and d then
		if a > 255 or b > 255 or c > 255 or d > 255 then return true end
		if a == 0 or a == 10 or a == 127 or a >= 224 then return true end
		if a == 169 and b == 254 then return true end
		if a == 172 and b >= 16 and b <= 31 then return true end
		if a == 192 and b == 168 then return true end
		if a == 100 and b >= 64 and b <= 127 then return true end
		if a == 198 and (b == 18 or b == 19) then return true end
	end
	return false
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
	if type(n) == "table" then
		local type_name = (n.type == "sing-box") and "Sing-Box" or trim(tostring(n.type or ""))
		local raw_rmk = trim(tostring(n.remarks or ""))
		local fallback_rmk = (raw_rmk ~= "" and raw_rmk) or trim(tostring(n[".name"] or n.id or ""))
		if n.protocol and (n.protocol == "_shunt" or n.protocol == "_iface" or n.protocol == "_urltest") then
			if n.protocol == "_shunt" then
				local s_lbl = i18n.translate("Simple Shunt")
				remarks = (type_name ~= "") and trim(string.format("%s：[%s]", type_name, s_lbl)) or s_lbl
			elseif n.protocol == "_urltest" and is_singbox_extended() and n.urltest_group_type == "fallback" then
				local p_lbl = trim((type_name ~= "" and (type_name .. " ") or "") .. i18n.translate("Fallback"))
				remarks = (fallback_rmk ~= "") and trim(string.format("%s：[%s]", p_lbl, fallback_rmk)) or p_lbl
			else
				local p_lbl = trim((type_name ~= "" and (type_name .. " ") or "") .. i18n.translate(n.protocol))
				remarks = (fallback_rmk ~= "") and trim(string.format("%s：[%s]", p_lbl, fallback_rmk)) or p_lbl
			end
		else
			if n.type == "sing-box" and n.protocol and n.protocol ~= "" then
				type_name = type_name .. " " .. format_singbox_proto_label(n)
			end
			if type_name ~= "" and fallback_rmk ~= "" then
				remarks = trim(string.format("%s：[%s]", type_name, fallback_rmk))
			elseif fallback_rmk ~= "" then
				remarks = fallback_rmk
			else
				remarks = type_name
			end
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
	if type(updates_map) == "table" and _M.record_delay_history_batch then
		pcall(_M.record_delay_history_batch, updates_map)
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



CRON_LEDGER_RAM_FILE = "/var/run/kwall_cron_ledger.json"
local CRON_LEDGER_MAX = 40

function read_cron_ledger()
	if not fs.access(CRON_LEDGER_RAM_FILE) then return {} end
	local raw = fs.readfile(CRON_LEDGER_RAM_FILE) or ""
	if raw == "" then return {} end
	local ok, tbl = pcall(jsonc.parse, raw)
	if ok and type(tbl) == "table" then
		return tbl
	end
	return {}
end

function append_cron_ledger(entry)
	if type(entry) ~= "table" then return false end
	pcall(fs.mkdirr, "/var/run")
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
	local tmp_p = CRON_LEDGER_RAM_FILE .. ".tmp." .. tostring(pid)
	fs.writefile(tmp_p, serialized)
	if not os.rename(tmp_p, CRON_LEDGER_RAM_FILE) then
		pcall(fs.remove, tmp_p)
		fs.writefile(CRON_LEDGER_RAM_FILE, serialized)
	end
	return true
end

function clear_cron_ledger()
	pcall(fs.remove, CRON_LEDGER_RAM_FILE)
	pcall(fs.remove, CACHE_PATH .. "/cron_ledger.json")
	pcall(fs.remove, TMP_PATH .. "/cron_ledger.json")
	return true
end

LOGBOOK_RAM_FILE = "/var/run/kwall_logbook.json"
LOGBOOK_MAX_ENTRIES = 40

local function _acquire_logbook_lock()
	if not nixio or type(nixio.open) ~= "function" then return nil end
	fs.mkdirr("/var/lock")
	local lf = nixio.open("/var/lock/kwall_logbook.lock", "w", 600)
	if not lf then return nil end
	for _ = 1, 4 do
		if lf:lock("tlock") then return lf end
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

local function _write_logbook_atomic(entries)
	fs.mkdirr("/var/run")
	local raw = jsonc.stringify(entries) or "[]"
	local tmp = LOGBOOK_RAM_FILE .. ".tmp." .. tostring((nixio and nixio.getpid and nixio.getpid()) or math.random(10000, 99999))
	fs.writefile(tmp, raw)
	if not os.rename(tmp, LOGBOOK_RAM_FILE) then
		pcall(fs.remove, tmp)
		fs.writefile(LOGBOOK_RAM_FILE, raw)
	end
end

local function _load_logbook_unlocked()
	if not fs.access(LOGBOOK_RAM_FILE) then return {} end
	local ok, tbl = pcall(jsonc.parse, fs.readfile(LOGBOOK_RAM_FILE) or "")
	if ok and type(tbl) == "table" then return tbl end
	return {}
end

function read_logbook()
	if not fs.access(LOGBOOK_RAM_FILE) then
		return { entries = {}, warn_count = 0, error_count = 0 }
	end
	local entries = _load_logbook_unlocked()
	local warn_cnt, err_cnt = 0, 0
	for _, it in ipairs(entries) do
		if type(it) == "table" then
			local lv = tostring(it.level or "info")
			local rec_ts = tonumber(it.recovered_ts) or 0
			local is_rec = rec_ts > 0 and rec_ts >= (tonumber(it.last_ts) or 0)
			if not is_rec then
				if lv == "error" then
					err_cnt = err_cnt + 1
				elseif lv == "warn" then
					warn_cnt = warn_cnt + 1
				end
			end
		end
	end
	return {
		entries = entries,
		warn_count = warn_cnt,
		error_count = err_cnt,
	}
end

function record_logbook_event(kind, level, subject, msg)
	kind = trim(tostring(kind or "engine.event"))
	level = trim(tostring(level or "info")):lower()
	if level ~= "info" and level ~= "warn" and level ~= "error" then
		level = "info"
	end
	subject = trim(tostring(subject or ""))
	local clean_msg = trim(tostring(msg or "")):gsub("\27%[[0-9;]*m", ""):gsub("%s+", " ")
	if clean_msg ~= "" and type(mask_log_credentials) == "function" then
		clean_msg = mask_log_credentials(clean_msg)
	end
	clean_msg = clean_msg:sub(1, 240)
	if clean_msg == "" then return false end

	local lf = _acquire_logbook_lock()
	local entries = _load_logbook_unlocked()
	local now_ts = os.time() or 0
	local folded = false
	local prev_msg = nil

	for idx = 1, math.min(#entries, 12) do
		local e = entries[idx]
		if type(e) == "table" and e.kind == kind and tostring(e.subject or "") == subject then
			if e.level == level and (idx == 1 or (level ~= "info" and (now_ts - (tonumber(e.last_ts) or 0)) <= 86400)) then
				prev_msg = e.msg
				e.count = (tonumber(e.count) or 1) + 1
				e.last_ts = now_ts
				e.msg = clean_msg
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
		})
	end

	while #entries > LOGBOOK_MAX_ENTRIES do
		table.remove(entries)
	end

	pcall(_write_logbook_atomic, entries)
	_release_logbook_lock(lf)

	-- Sync critical error-level faults (without repeated fold spam) to OpenWrt syslog ring buffer
	if level == "error" and (not folded or prev_msg ~= clean_msg) and sys and type(sys.call) == "function" then
		local prefix = "[" .. kind .. "]" .. (subject ~= "" and (" (" .. subject .. ") ") or " ")
		pcall(sys.call, "logger -p daemon.err -t " .. util.shellquote(appname) .. " " .. util.shellquote(prefix .. clean_msg) .. " >/dev/null 2>&1")
	end
	return true
end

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
		pcall(_write_logbook_atomic, entries)
	end
	_release_logbook_lock(lf)
	if need_rec then
		return record_logbook_event(kind, "info", subject, msg)
	end
	return false
end

function clear_logbook()
	local lf = _acquire_logbook_lock()
	pcall(fs.remove, LOGBOOK_RAM_FILE)
	_release_logbook_lock(lf)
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
	return get_cache_var("node_" .. tostring(node_id or "") .. "_socks_port")
end

function set_socks_port_to_cache(node_id, v)
	set_cache_var("node_" .. tostring(node_id or "") .. "_socks_port", v)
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
		if had then
			pcall(fs.remove, TMP_PATH .. "/unlock_cache.json")
			pcall(fs.remove, TMP_PATH .. "/ip_quality_cache.json")
		end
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
	pcall(fs.remove, TMP_PATH .. "/unlock_cache.json")
	pcall(fs.remove, TMP_PATH .. "/ip_quality_cache.json")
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

function write_sub_diff_cache(tbl)
	if type(tbl) ~= "table" then return false end
	fs.mkdirr(CACHE_PATH)
	local tmp_f = SUB_DIFF_FILE .. ".tmp." .. tostring((nixio and nixio.getpid and nixio.getpid()) or "0")
	fs.writefile(tmp_f, json_stringify(tbl) or "{}")
	os.rename(tmp_f, SUB_DIFF_FILE)
	if TMP_PATH and SUB_DIFF_FILE ~= (TMP_PATH .. "/sub_diff.json") then
		pcall(fs.remove, TMP_PATH .. "/sub_diff.json")
	end
	return true
end

function clear_sub_diff_entry(sid)
	if not sid or sid == "" then
		pcall(fs.remove, SUB_DIFF_FILE)
		if TMP_PATH then pcall(fs.remove, TMP_PATH .. "/sub_diff.json") end
		return true
	end
	local all = read_sub_diff_cache()
	if all[sid] ~= nil then
		all[sid] = nil
		return write_sub_diff_cache(all)
	end
	return false
end



_is_placeholder_node_addr = is_placeholder_node_addr

function get_version()
	local vf = CACHE_PATH .. "/kwall_version"
	if fs.access(vf) then
		local v = trim(fs.readfile(vf) or "")
		if v ~= "" then return (v:gsub("%-r(%d+)$", "-%1")) end
	end
	return _get_version_uncached()
end

-- Lazy submodule autoloader (__index chaining to _G for 100% package.seeall compatibility)
local _LAZY_SUBMODULES = {
	["_hot_clash_req"] = "api_reload",
	["_md5_string_pure"] = "api_diag",
	["alloc_ephemeral_tcp_port"] = "api_probe",
	["apply_runtime_core_loglevel"] = "api_probe",
	["arm_quickstart_calibration"] = "api_probe",
	["build_bootstrap_direct_dns_server"] = "api_probe",
	["assess_chain_protocol_compat"] = "api_diag",
	["audit_dns_topology"] = "api_diag",
	["audit_node_security"] = "api_diag",
	["build_hot_reload_state"] = "api_reload",
	["can_fast_core_reload_cursor"] = "api_reload",
	["can_hot_reload_cursor"] = "api_reload",
	["canonicalize_quick_rule_line"] = "api_diag",
	["cbi_dep_satisfied"] = "api_cbi",
	["cbi_preview"] = "api_cbi",
	["cbi_preview_protocol"] = "api_cbi",
	["check_system_clock_skew"] = "api_probe",
	["classify_pending_reload_mode"] = "api_reload",
	["did_wan_outage_occur"] = "api_probe",
	["evaluate_active_path_health"] = "api_probe",
	["explain_core_startup_error"] = "api_diag",
	["extract_importable_links_from_messy_text"] = "api_diag",
	["fetch_cert_details"] = "api_diag",
	["fetch_cert_sha256"] = "api_diag",
	["find_port_conflict_holder"] = "api_diag",
	["flush_dynamic_nftsets"] = "api_reload",
	["format_go_time"] = "api_cbi",
	["format_speed_mbps"] = "api_probe",
	["gen_crypto_material"] = "api_diag",
	["get_batch_nodes"] = "api_cbi",
	["get_bg_pkg_batch_status"] = "api_pkg",
	["get_effective_local_bypass_svcs"] = "api_diag",
	["get_installed_singbox_pkg_fast"] = "api_pkg",
	["get_last_reload_info"] = "api_reload",
	["get_local_service_candidates"] = "api_diag",
	["get_pcap_capture_capabilities"] = "api_diag",
	["get_router_lan_ipv4"] = "api_diag",
	["get_std_domain"] = "api_cbi",
	["get_tmp_free_mb"] = "api_diag",
	["_get_version_uncached"] = "api_pkg",
	["has_node_cycle"] = "api_cbi",
	["is_cgroup_control_name"] = "api_diag",
	["is_ephemeral_draft_id"] = "api_cbi",
	["is_hk_node"] = "api_probe",
	["is_private_or_overlay_host"] = "api_diag",
	["is_self_dns_port53_loop"] = "api_diag",
	["is_singbox_ge_1_15"] = "api_diag",
	["mask_log_credentials"] = "api_diag",
	["match_node_rule"] = "api_cbi",
	["migrate_legacy_configs"] = "api_migrate",
	["parse_http_date_utc"] = "api_probe",
	["prepare_ephemeral_cbi_draft"] = "api_cbi",
	["prepare_fast_core_reload_files"] = "api_reload",
	["prepare_preflight_check_file"] = "api_reload",
	["preview_pcap_packets"] = "api_diag",
	["probe_socks5_quic_udp443"] = "api_probe",
	["probe_tcp_endpoints_concurrent"] = "api_probe",
	["probe_warp_clean_endpoints"] = "api_probe",
	["read_speed_cache"] = "api_probe",
	["read_trace_session"] = "api_probe",
	["read_udp_cache"] = "api_probe",
	["record_reload_telemetry"] = "api_reload",
	["get_all_delay_history_summaries"] = "api_probe",
	["get_node_delay_history_report"] = "api_probe",
	["read_delay_history_summary_map"] = "api_probe",
	["record_delay_history_batch"] = "api_probe",
	["record_speed_cache"] = "api_probe",
	["record_udp_cache"] = "api_probe",
	["repair_dangling_node_references"] = "api_diag",
	["resolve_hosts_parallel_cached"] = "api_probe",
	["return_map"] = "api_cbi",
	["run_batch_singbox_harness"] = "api_probe",
	["run_batch_udptest"] = "api_probe",
	["run_ephemeral_singbox"] = "api_probe",
	["run_batch_urltest"] = "api_probe",
	["run_bg_pkg_batch_worker"] = "api_pkg",
	["run_single_node_speed_microtest"] = "api_probe",
	["run_stall_probe_batch"] = "api_probe",
	["run_subscription_post_workflow"] = "api_probe",
	["run_underlay_direct_harness"] = "api_probe",
	["save_hot_reload_snapshot"] = "api_reload",
	["save_quickstart_summary"] = "api_probe",
	["scan_dangling_node_references"] = "api_diag",
	["score_quickstart_affinity"] = "api_probe",
	["select_optimal_quickstart_node"] = "api_probe",
	["set_default_cbi"] = "api_cbi",
	["set_type_cbi"] = "api_cbi",
	["sha256_to_base64"] = "api_diag",
	["sha256_to_hex"] = "api_diag",
	["smart_prescreen_nodes"] = "api_probe",
	["snapshot_wan_carrier_state"] = "api_probe",
	["start_bg_pkg_batch_update"] = "api_pkg",
	["start_controlled_pcap_capture"] = "api_diag",
	["start_trace_session"] = "api_probe",
	["stop_or_burn_pcap_capture"] = "api_diag",
	["stop_trace_session"] = "api_probe",
	["sync_hot_reload_firewall_snapshot"] = "api_reload",
	["sync_hot_reload_snapshot_target"] = "api_reload",
	["sync_renamed_sub_group"] = "api_cbi",
	["sync_system_clock_direct"] = "api_probe",
	["to_pkg_check_batch"] = "api_pkg",
	["try_clash_api_hot_reload"] = "api_reload",
	["try_hot_reload"] = "api_reload",
	["type_cbi_section"] = "api_cbi",
	["validate_chain_proxy"] = "api_diag",
	["validate_custom_outbound_schema"] = "api_diag",
	["verify_tar_gz_safe"] = "api_diag",
}
local _rawget = _ROOT_G.rawget
local _require = _ROOT_G.require
_ROOT_G.setmetatable(_M, {
	__index = function(t, k)
		local sub = _LAZY_SUBMODULES[k]
		if sub then
			_LAZY_SUBMODULES[k] = nil
			_require("luci.kwall." .. sub)
			local v = _rawget(t, k)
			if v ~= nil then return v end
		end
		return _ROOT_G[k]
	end
})
