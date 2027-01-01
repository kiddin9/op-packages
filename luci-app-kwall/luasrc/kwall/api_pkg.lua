-- Copyright (C) 2026 kiddin9
-- Lazy-loaded KWall API extension module (transparently mounted into luci.kwall.api)
local _M = require "luci.kwall.api"
local com = _M._com
local is_placeholder_node_addr = _M._is_placeholder_node_addr
setfenv(1, _M)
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

function _get_version_uncached()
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

