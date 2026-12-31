#!/usr/bin/lua

local api = require ("luci.kwall.api")
local appname = api.appname
local sys = api.sys
local jsonc = api.jsonc
local fs = api.fs
local uci, uci_get, uci_set, uci_del, uci_foreach, uci_save = api.uci, api.uci_get_c, api.uci_set_c, api.uci_del_c, api.uci_foreach_c, api.uci_save_c

-- [[ 逻辑锁 Start ]] --
local update_lock
if not _G._KWALL_EXPORT_RULE_HELPERS then
-- Both update scripts use the same lockf lock; the kernel releases it on exit.
update_lock = api.nixio.open(api.LOCK_PREFIX .. "_sub_rule.lock", api.nixio.open_flags("rdwr", "creat"))
if not update_lock then
	api.log("无法打开订阅/规则更新锁，退出。")
	os.exit(1)
end
-- Scheduled updates wait for the lock; manual requests may skip a busy lock.
if not update_lock:lock("tlock") then
	if arg[3] ~= "cron" and arg[3] ~= "auto_sync" then
		api.log("订阅或规则更新正在运行，本次请求跳过。")
		os.exit(0)
	end
	local running = ({s = "订阅", r = "规则更新"})[update_lock:read(1)] or "订阅/规则更新"
	update_lock:seek(0)
	api.log("[" .. running .. "]实例正在运行，[规则更新]进入队列等待...")
	if not update_lock:lock("lock") then
		api.log("无法取得更新锁，计划任务失败。")
		os.exit(1)
	end
end
-- Record the running task in the same file: s = subscription, r = rule update.
update_lock:write("r")
update_lock:seek(0)
api.uci:revert(api.c_config)
math.randomseed(os.time() + math.floor(os.clock() * 1000))
end
-- [[ 逻辑锁 End ]] --

local arg = arg or {}
local arg1 = arg[1]
local arg2 = arg[2]
local arg3 = arg[3]

local rule_t0_ms = (api.read_monotonic_ms and api.read_monotonic_ms()) or ((os.time() or 0) * 1000)
local nftable_name = "inet kwall"
local rule_path = "/usr/share/kwall/rules"
local reboot = 0
local changed_rules = {}
local gfwlist_update = "0"
local chnroute_update = "0"
local chnroute6_update = "0"
local chnlist_update = "0"
local geosite_update = "0"

local excluded_domain = {"apple.com","sina.cn","sina.com.cn","baidu.com","byr.cn","jlike.com","weibo.com","zhongsou.com","youdao.com","sogou.com","so.com","soso.com","aliyun.com","taobao.com","jd.com","qq.com","bing.com"}

local function to_url_list(raw_val, default_list)
	local out, seen = {}, {}
	if type(raw_val) == "table" then
		for _, item in ipairs(raw_val) do
			local u = api.trim(tostring(item or ""))
			if u ~= "" and not seen[u] then
				seen[u] = true
				out[#out + 1] = u
			end
		end
	elseif type(raw_val) == "string" then
		for item in raw_val:gmatch("%S+") do
			local u = api.trim(item)
			if u ~= "" and not seen[u] then
				seen[u] = true
				out[#out + 1] = u
			end
		end
	end
	if #out == 0 then
		return default_list
	end
	return out
end

-- Curated authoritative multi-source feeds + automatic cross-CDN disaster fallbacks.
-- Primary raw/@release GitHub feeds automatically unlock jsDelivr + Fastly + multi-mirror failover via api.curl_github.
local BUILTIN_RULE_SOURCES = {
	gfwlist_primary = {
		"https://raw.githubusercontent.com/Loyalsoldier/v2ray-rules-dat/release/gfw.txt",
	},
	gfwlist_fallback = {
		"https://github.com/Loyalsoldier/v2ray-rules-dat/releases/latest/download/gfw.txt",
		"https://raw.githubusercontent.com/Loukky/gfwlist-by-loukky/HEAD/gfwlist.txt",
	},
	chnroute_primary = {
		"https://ispip.clang.cn/all_cn.txt",
		"https://raw.githubusercontent.com/gaoyifan/china-operator-ip/ip-lists/china.txt",
	},
	chnroute_fallback = {
		"https://raw.githubusercontent.com/soffchen/GeoIP2-CN/release/CN-ip-cidr.txt",
	},
	chnroute6_primary = {
		"https://ispip.clang.cn/all_cn_ipv6.txt",
		"https://raw.githubusercontent.com/gaoyifan/china-operator-ip/ip-lists/china6.txt",
	},
	chnlist_primary = {
		"https://raw.githubusercontent.com/Loyalsoldier/v2ray-rules-dat/release/china-list.txt",
		"https://raw.githubusercontent.com/Loyalsoldier/v2ray-rules-dat/release/apple-cn.txt",
	},
	chnlist_fallback = {
		"https://github.com/Loyalsoldier/v2ray-rules-dat/releases/latest/download/china-list.txt",
		"https://github.com/Loyalsoldier/v2ray-rules-dat/releases/latest/download/apple-cn.txt",
		"https://raw.githubusercontent.com/felixonmars/dnsmasq-china-list/HEAD/accelerated-domains.china.conf",
	},
	geosite_candidates = {
		"https://raw.githubusercontent.com/Loyalsoldier/v2ray-rules-dat/release/geosite.dat",
		"https://github.com/Loyalsoldier/v2ray-rules-dat/releases/latest/download/geosite.dat",
		"https://github.com/MetaCubeX/meta-rules-dat/releases/latest/download/geosite.dat",
	},
}
local asset_location = uci_get("@global_rules[0]", "v2ray_location_asset") or "/usr/share/v2ray/"
asset_location = asset_location:match("/$") and asset_location or (asset_location .. "/")
local log = function(...) api.log(...) end
local tmpfs_asset_dir = "/tmp/etc/kwall_assets/"
local FLASH_SAFE_RESERVE_BYTES = 1048576
local backup_path = "/tmp/kwall_bak_v2ray/"

local function get_mount_avail_bytes(target_path)
	local sim_kb = tonumber(os.getenv("KWALL_SIM_FREE_KB") or "")
	if sim_kb and sim_kb >= 0 then
		return math.floor(sim_kb * 1024)
	end
	local probe = tostring(target_path or "/")
	while probe ~= "" and probe ~= "/" and not fs.access(probe) do
		probe = probe:match("^(.*)/[^/]+/?$") or "/"
	end
	if probe == "" then probe = "/" end
	local out = sys.exec("LC_ALL=C df -Pk " .. api.util.shellquote(probe) .. " 2>/dev/null | awk 'NR==2 {print $4}'") or ""
	local kb = tonumber(out:match("(%d+)"))
	return kb and (kb * 1024) or nil
end

local function get_reclaimable_overlay_bytes(dest_path)
	local upper_p = "/overlay/upper" .. tostring(dest_path or "")
	if fs.access(upper_p) then
		return tonumber(fs.stat(upper_p, "size") or 0) or 0
	end
	if not fs.access("/rom" .. tostring(dest_path or "")) and fs.access(dest_path) then
		return tonumber(fs.stat(dest_path, "size") or 0) or 0
	end
	return 0
end

local function safe_install_flash_file(src_tmp, dest_path, label_name, allow_tmpfs_fallback)
	local new_sz = tonumber(fs.stat(src_tmp, "size") or 0) or 0
	if new_sz <= 0 then
		return false, "empty_source"
	end
	local dest_dir = dest_path:match("^(.*)/[^/]+$") or "/"
	local is_tmp_dest = (dest_path:find("^/tmp/") ~= nil or dest_path:find("^/var/") ~= nil)
	if not is_tmp_dest then
		local avail = get_mount_avail_bytes(dest_dir)
		local reclaim = get_reclaimable_overlay_bytes(dest_path)
		local needed = math.max(0, new_sz - reclaim) + FLASH_SAFE_RESERVE_BYTES
		if avail and avail < needed then
			if allow_tmpfs_fallback then
				local base = dest_path:match("([^/]+)$") or "asset.dat"
				local ram_dst = tmpfs_asset_dir .. base
				fs.mkdirr(tmpfs_asset_dir)
				local rc_ram = sys.call(string.format("mv -f %s %s", api.util.shellquote(src_tmp), api.util.shellquote(ram_dst)))
				if rc_ram == 0 and (tonumber(fs.stat(ram_dst, "size") or 0) == new_sz) then
					if avail >= 65536 then
						fs.mkdirr(dest_dir)
						sys.call(string.format("ln -sf %s %s 2>/dev/null", api.util.shellquote(ram_dst), api.util.shellquote(dest_path)))
					end
					log(string.format("警告：%s 因 Flash 剩余空间不足 (剩余 %.2f MB < 需预留 %.2f MB)，已自动降级暂存至内存 (%s) 以保护系统配置分区。",
						tostring(label_name), avail / 1048576, needed / 1048576, ram_dst))
					return true, "tmpfs_fallback"
				end
			end
			api.remove(src_tmp)
			log(string.format("%s 更新失败：Flash 存储剩余空间不足 (剩余 %.2f MB，安全写入需 %.2f MB)，已中止覆盖以保护路由器配置分区。",
				tostring(label_name), (avail or 0) / 1048576, needed / 1048576))
			return false, "enospc"
		end
	end
	fs.mkdirr(dest_dir)
	local stage_dst = dest_path .. ".kwltmp"
	local q_src = api.util.shellquote(src_tmp)
	local q_stage = api.util.shellquote(stage_dst)
	local q_dst = api.util.shellquote(dest_path)
	local rc = sys.call(string.format("cp -f %s %s && mv -f %s %s", q_src, q_stage, q_stage, q_dst))
	if rc ~= 0 or (tonumber(fs.stat(dest_path, "size") or 0) ~= new_sz) then
		api.remove(stage_dst)
		-- Reclaim-in-place retry if staging alongside old upper copy hit tight JFFS2/UBIFS space
		rc = sys.call(string.format("cp -f %s %s", q_src, q_dst))
		if rc ~= 0 or (tonumber(fs.stat(dest_path, "size") or 0) ~= new_sz) then
			api.remove(src_tmp)
			log(string.format("%s 更新失败：写入目标路径 %s 校验未通过 (磁盘空间不足或只读文件系统)。", tostring(label_name), dest_path))
			return false, "write_failed"
		end
	end
	api.remove(src_tmp)
	return true, "ok"
end
local is_auto_sync = (arg3 == "auto_sync")
local boot_socks = api.trim(os.getenv("KWALL_BOOT_SOCKS") or "")

local rule_sync_state_file = api.trim(os.getenv("KWALL_RULE_SYNC_STATE_FILE") or "")
if rule_sync_state_file == "" then
	rule_sync_state_file = rule_path .. "/.last_update"
end

local function write_rule_sync_marker(st)
	local dir = rule_sync_state_file:match("^(.*)/[^/]+$")
	if dir and dir ~= "" then fs.mkdirr(dir) end
	local tmp_f = rule_sync_state_file .. ".tmp"
	local payload = tostring(os.time()) .. "|" .. tostring(st) .. "\n"
	if fs.writefile(tmp_f, payload) then
		if not os.rename(tmp_f, rule_sync_state_file) then
			api.remove(tmp_f)
			fs.writefile(rule_sync_state_file, payload)
		end
	end
end

local is_manual_session = (arg3 == "manual")
local rule_manual_log = api.CACHE_PATH .. "/rule_manual.log"
local rule_manual_state = api.CACHE_PATH .. "/rule_manual.state"
local rule_had_error = false
local rule_had_warn = false

local function write_rule_state(st)
	if is_manual_session then
		fs.mkdirr(api.CACHE_PATH)
		fs.writefile(rule_manual_state, st .. "|" .. tostring(os.time()))
	end
end

local function append_rule_log(msg)
	if is_manual_session then
		fs.mkdirr(api.CACHE_PATH)
		local f = io.open(rule_manual_log, "a")
		if f then
			f:write(os.date("%Y-%m-%d %H:%M:%S: ") .. tostring(msg) .. "\n")
			f:close()
		end
	end
end

if is_manual_session then
	write_rule_state("running")
end

if arg3 == "cron" then
	arg2 = nil
end

log = function(...)
	local msg = table.concat({...}, " ")
	if msg:find("发生错误") or msg:find("失败") or msg:find("异常") then
		rule_had_error = true
	elseif msg:find("跳过") or msg:find("警告") then
		rule_had_warn = true
	end
	if is_manual_session then
		append_rule_log(msg)
	end
	if arg1 then
		if arg1 == "log" then
			api.log(...)
		elseif arg1 == "print" then
			local result = os.date("%Y-%m-%d %H:%M:%S: ") .. msg
			print(result)
		end
	end
end

--gen cache for nftset from file
local function gen_cache(set_name, ip_type, input_file, output_file)
	local tmp_set_name = set_name .. "_tmp_" .. os.time()
	local final_set_name = set_name .. "_static"
	local f_in = io.open(input_file, "r")
	if not f_in then return false end
	local nft_pipe = io.popen("nft -f -", "w")
	if not nft_pipe then
		f_in:close()
		return false
	end
	nft_pipe:write('#!/usr/sbin/nft -f\n')
	nft_pipe:write(string.format('add table %s\n', nftable_name))
	nft_pipe:write(string.format('add set %s %s { type %s; flags interval; auto-merge; }\n', nftable_name, tmp_set_name, ip_type))
	local count = 0
	local batch_size = 500
	local in_batch = false
	for line in f_in:lines() do
		local ip = line:match("^%s*(.-)%s*$")
		if ip and ip ~= "" then
			if not in_batch then
				nft_pipe:write(string.format('add element %s %s { ', nftable_name, tmp_set_name))
				in_batch = true
			else
				nft_pipe:write(", ")
			end
			nft_pipe:write(ip)
			count = count + 1
			if count % batch_size == 0 then
				nft_pipe:write(" }\n")
				in_batch = false
			end
		end
	end
	if in_batch then
		nft_pipe:write(" }\n")
	end
	f_in:close()

	local success = nft_pipe:close()
	if not (success == true or success == 0) then
		os.execute(string.format('nft delete set %s %s 2>/dev/null', nftable_name, tmp_set_name))
		return false
	end
	os.execute(string.format('nft list set %s %s | sed "s/%s/%s/g" > %s', nftable_name, tmp_set_name, tmp_set_name, final_set_name, api.util.shellquote(output_file)))
	os.execute(string.format('nft delete set %s %s 2>/dev/null', nftable_name, tmp_set_name))
	return (fs.stat(output_file, "size") or 0) > 0
end

-- curl (automatic state-aware GitHub routing: direct over active proxy, multi-mirror pool when unproxied, direct WAN in returnhome)
local function extract_header_and_code(raw_out)
	local http_code = 0
	local header_str = ""
	if raw_out and raw_out ~= "" then
		local body, code = raw_out:match("^(.-)%s*([0-9]+)$")
		if code then
			http_code = tonumber(code) or 0
			header_str = body:gsub("\r", "")
		else
			http_code = tonumber(raw_out:match("(%d+)%s*$")) or 0
		end
	end
	return http_code, header_str
end

local is_force_no_etag = (arg3 == "force")

local function curl(url, file, cond_target_path)
	local args = {
		"-fskL",
		is_auto_sync and "--retry 1" or "--retry 3",
		is_auto_sync and "--connect-timeout 4" or "--connect-timeout 3",
		is_auto_sync and "--max-time 120" or "--max-time 300",
		"--speed-limit 51200 --speed-time 15",
		"-H 'Accept: */*'",
		'-A "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/142.0.0.0 Safari/537.36"',
		"--dump-header -",
		"-w '\n%{http_code}'"
	}
	local allow_304 = false
	if cond_target_path and api.build_conditional_curl_headers then
		local cond_hdrs = api.build_conditional_curl_headers(url, cond_target_path, is_force_no_etag)
		if #cond_hdrs > 0 then
			allow_304 = true
			for _, ch in ipairs(cond_hdrs) do
				args[#args + 1] = ch
			end
		end
	end
	if file then
		args[#args + 1] = "-o " .. api.util.shellquote(file)
	end
	local return_code, result = api.curl_github(url, nil, args, {
		boot_socks = boot_socks,
		allow_304 = allow_304,
		validate = function(raw_out)
			if not file then return true end
			local sz = tonumber(fs.stat(file, "size") or 0)
			if sz <= 0 then return false end
			local _, hdr = extract_header_and_code(raw_out)
			if hdr ~= "" then
				local expected = nil
				for cl in hdr:gmatch("[Cc]ontent%-[Ll]ength:%s*(%d+)") do
					local n = tonumber(cl)
					if n and n > 0 then expected = n end
				end
				if expected and expected ~= sz then
					return false
				end
			end
			return true
		end
	})
	local http_code, header_str = extract_header_and_code(result)
	return return_code, http_code, header_str
end

--check excluded domain
local excluded_map = {}
for _, d in ipairs(excluded_domain) do
	excluded_map[d] = true
end
local function check_excluded_domain(value)
	if not value or value == "" then return false end
	value = value:lower()
	local eq_pos = value:find("=", 1, true)
	if eq_pos then
		value = value:sub(eq_pos + 1)
	end
	if value:sub(1,1) == "/" then
		value = value:sub(2)
	end
	local slash_pos = value:find("/", 1, true)
	local colon_pos = value:find(":", 1, true)
	local cut_pos
	if slash_pos and colon_pos then
		cut_pos = (slash_pos < colon_pos) and slash_pos or colon_pos
	else
		cut_pos = slash_pos or colon_pos
	end
	if cut_pos then
		value = value:sub(1, cut_pos - 1)
	end
	value = value:gsub("^%.*", ""):gsub("%.*$", "")
	while value do
		if excluded_map[value] then
			return true
		end
		local dot_pos = value:find(".", 1, true)
		if not dot_pos then
			break
		end
		value = value:sub(dot_pos + 1)
	end
	return false
end

-- 替代 string.find 查找 "^[#!\\[@]+"
local function is_comment_line(s)
	if not s or s == "" then return false end
	local b = s:byte(1)
	-- '#' = 35, '!' = 33, '\' = 92, '[' = 91, '@' = 64
	if b == 35 or b == 33 or b == 92 or b == 91 or b == 64 then
		return true
	end
	return false
end

-- IPv4 检测，替代 string.find "^%d+%.%d+%.%d+%.%d+"
-- IPv4 cidr检测，替代 string.find "^%d+%.%d+%.%d+%.%d+[%/][%d]+$"
local function is_ipv4(s, check_cidr)
	local dot = 0
	local seg_start = 1
	local len = #s
	local mask_start = nil
	local i = 1
	while i <= len do
		local b = s:byte(i)
		if b >= 48 and b <= 57 then
			-- 数字，继续
		elseif b == 46 then  -- "."
			dot = dot + 1
			if dot > 3 or i == seg_start then return false end
			local seg = tonumber(s:sub(seg_start, i - 1))
			if not seg or seg > 255 then return false end
			seg_start = i + 1
		elseif b == 47 then  -- "/"
			if not check_cidr then return false end
			if dot ~= 3 or i == seg_start then return false end
			local seg = tonumber(s:sub(seg_start, i - 1))
			if not seg or seg > 255 then return false end
			mask_start = i + 1
			break
		else
			return false
		end
		i = i + 1
	end
	-- 如果没有 CIDR，则检查最后一段即可
	if not check_cidr or not mask_start then
		if dot ~= 3 or seg_start > len then return false end
		local seg = tonumber(s:sub(seg_start))
		return seg and seg <= 255 or false
	end
	-- CIDR 掩码检查
	if mask_start > len then return false end
	local mask = tonumber(s:sub(mask_start))
	return mask and mask >= 0 and mask <= 32 or false
end

local function is_ipv4_cidr(s)
	return is_ipv4(s, true)
end

local function is_ipv6(s, check_cidr)
	local first = s:byte(1)
	local last = s:byte(#s)
	if first == 91 and last == 93 then  -- "[" and "]"
		s = s:sub(2, -2)
	end
	local len = #s
	local i = 1
	local seg_len = 0
	local segs = 0
	local saw_dc = false  -- 是否出现 "::"
	local b
	while i <= len do
		b = s:byte(i)
		-- CIDR 部分
		if b == 47 then  -- '/'
			if not check_cidr then
				return false
			end
			-- 处理 "/" 之前的段
			if seg_len > 0 then segs = segs + 1 end
			if (not saw_dc and segs ~= 8) or (saw_dc and segs > 8) then return false end
			-- 解析掩码
			i = i + 1
			if i > len then return false end
			local mask = 0
			while i <= len do
				b = s:byte(i)
				if b < 48 or b > 57 then return false end
				mask = mask * 10 + (b - 48)
				if mask > 128 then return false end
				i = i + 1
			end
			-- CIDR 解析成功
			return true
		end
		-- 冒号处理（: 或 ::）
		if b == 58 then
			local nextb = (i+1 <= len) and s:byte(i+1) or 0
			-- "::"
			if nextb == 58 then
				if saw_dc then return false end
				saw_dc = true
				if seg_len > 0 then segs = segs + 1 end
				seg_len = 0
				i = i + 2
			else
				-- 普通 ":"
				if seg_len == 0 then return false end
				segs = segs + 1
				seg_len = 0
				i = i + 1
			end
		else
			-- hex 数字
			local is_hex =
				(b >= 48 and b <= 57) or   -- 0-9
				(b >= 65 and b <= 70) or   -- A-F
				(b >= 97 and b <= 102)     -- a-f
			if not is_hex then return false end
			seg_len = seg_len + 1
			if seg_len > 4 then return false end
			i = i + 1
		end
	end
	if seg_len > 0 then segs = segs + 1 end
	if not saw_dc then return segs == 8 end
	return segs <= 8
end

-- IPv6 cidr检测，替代 string.find ":-[%x]+%:+[%x]-[%/][%d]+$"
local function is_ipv6_cidr(s)
	return is_ipv6(s, true)
end

-- 检测是否含有冒号，替代 string.find(line, ":")
local function has_colon(s)
	for i = 1, #s do
		if s:byte(i) == 58 then  -- ':'
			return true
		end
	end
	return false
end

-- 域名提取，替代 string.match "([%w%-]+%.[%w%.%-]+)[%/%*]*"
local function extract_domain(s)
	if not s or s == "" then return nil end
	local len = #s
	local start = nil
	local last_dot = nil
	for i = 1, len do
		local b = s:byte(i)
		-- 允许的域名字符：a-zA-Z0-9.-
		if (b >= 48 and b <= 57) or (b >= 65 and b <= 90) or (b >= 97 and b <= 122) or b == 45 or b == 46 then
			if not start then start = i end
			if b == 46 then last_dot = i end
		else
			if start then
				if last_dot and last_dot > start then
					local domain = s:sub(start, i - 1)
					while domain:byte(1) == 46 do
						domain = domain:sub(2)
					end
					return domain
				else
					start = nil
					last_dot = nil
				end
			end
		end
	end
	if start and last_dot and last_dot > start then
		local domain = s:sub(start)
		while domain:byte(1) == 46 do
			domain = domain:sub(2)
		end
		return domain
	end
	return nil
end

local function non_file_check(file_path, header_content)
	local remote_file_size = nil
	local local_file_size = tonumber(fs.stat(file_path, "size") or 0)
	if local_file_size == 0 then
		log("下载文件为空或读取出错。")
		return true
	end
	if header_content and header_content ~= "" then
		for size in header_content:gmatch("[Cc]ontent%-[Ll]ength:%s*(%d+)") do
			local s = tonumber(size)
			if s and s > 0 then
				remote_file_size = s
			end
		end
	end
	if remote_file_size and remote_file_size ~= local_file_size then
		log(string.format("校验出错：远程 %dB, 下载 %dB", remote_file_size, local_file_size))
		return true
	end
	return false
end

-- 检查 Geo 所有分类的边界，每个分类抽查首条规则，仅用于识别 Geo 格式。
local function validate_geo_file(file_path, geo_type)
	if geo_type ~= "geoip" and geo_type ~= "geosite" then return false end
	local file = io.open(file_path, "rb")
	if not file then return false end
	local size = file:seek("end")
	if not size or size == 0 or not file:seek("set", 0) then file:close(); return false end
	local pos, rules = 0, 0
	-- 使用文件自身的读取缓冲，跳过内容时直接定位，无需维护额外缓冲区。
	local function skip(length, limit)
		assert(length <= limit - pos)
		pos = pos + length
		assert(file:seek("set", pos))
	end
	-- 未指定数值上限时，仅检查并跳过变长整数，避免 64 位属性值的精度问题。
	local function varint(limit, maximum)
		local value, factor = 0, 1
		for i = 1, 10 do
			assert(pos < limit)
			local byte = assert(file:read(1)):byte()
			pos = pos + 1
			assert(i < 10 or byte <= 1)
			if maximum then
				local digit = byte % 128
				assert(digit <= math.floor((maximum - value) / factor))
				value = value + digit * factor
			end
			if byte < 128 then return value end
			factor = factor * 128
		end
		error(false)
	end
	-- 字段定义：编码类型、子消息类型（可选）、数值上限（可选）。
	local schema = {
		list = {{2, geo_type}},
		geoip = {{2}, {2, "cidr"}, {0}},
		geosite = {{2}, {2, "domain"}},
		cidr = {{2}, {0, nil, 4294967295}},
		domain = {{0, nil, 3}, {2}, {2, "attribute"}},
		attribute = {{2}, {0}, {0}}
	}
	local parse
	parse = function(kind, limit)
		local values, entries = {}, 0
		local is_entry = kind == "geoip" or kind == "geosite"
		while pos < limit do
			if is_entry and values[1] and values[1] > 0 and entries > 0 then
				skip(limit - pos, limit)
				return
			end
			local tag = varint(limit, 4294967295)
			local field, wire = math.floor(tag / 8), tag % 8
			local spec = schema[kind][field]
			assert(field > 0 and (not spec or wire == spec[1]))
			local value
			if wire == 0 then
				value = varint(limit, spec and spec[3])
			elseif wire == 2 then
				value = varint(limit, limit - pos)
				assert(value <= limit - pos)
				if spec and spec[2] and not (is_entry and entries > 0) then
					parse(spec[2], pos + value)
				else
					skip(value, limit)
				end
				if spec and spec[2] then entries = entries + 1 end
			elseif wire == 1 or wire == 5 then
				skip(wire == 1 and 8 or 4, limit)
			else
				-- Geo 格式不使用 Protobuf 分组字段。
				error(false)
			end
			if spec then values[field] = value end
		end
		if kind == "list" then
			assert(entries > 0 and rules > 0)
		elseif kind == "geoip" or kind == "geosite" or kind == "attribute" then
			assert(values[1] and values[1] > 0)
		elseif kind == "cidr" then
			assert(values[1] == 4 or values[1] == 16)
			assert((values[2] or 0) <= (values[1] == 4 and 32 or 128))
			rules = rules + 1
		elseif kind == "domain" then
			assert(values[2] and values[2] > 0)
			rules = rules + 1
		end
	end
	local valid = pcall(parse, "list", size)
	file:close()
	return valid
end

-- O(N log N) Reversed-Label Suffix-Trie Subdomain Pruner:
-- Eliminates redundant child domains (e.g. `mail.google.com`) when a parent suffix domain (`google.com`)
-- is already present in a domain-suffix rule table, without ever mis-pruning `google.com.hk` or `mygoogle.com`.
local function prune_subdomain_suffixes(domain_set)
	local items = {}
	for dom, _ in pairs(domain_set or {}) do
		if type(dom) == "string" and dom ~= "" then
			local d = dom:lower():gsub("^%.+", ""):gsub("%.+$", "")
			if d ~= "" then
				local labels = {}
				for lbl in d:gmatch("[^%.]+") do
					labels[#labels + 1] = lbl
				end
				if #labels >= 2 then
					items[#items + 1] = { dom = d, labels = labels, n = #labels }
				end
			end
		end
	end
	table.sort(items, function(a, b)
		if a.n ~= b.n then return a.n < b.n end
		return a.dom < b.dom
	end)
	local trie = {}
	local kept = {}
	local pruned = 0
	local TERM = 0
	for i = 1, #items do
		local it = items[i]
		local lbs = it.labels
		local cur = trie
		local covered = false
		for j = it.n, 1, -1 do
			local seg = lbs[j]
			local nxt = cur[seg]
			if nxt then
				if nxt[TERM] then
					covered = true
					break
				end
				cur = nxt
			else
				for k = j, 1, -1 do
					local created = {}
					cur[lbs[k]] = created
					cur = created
				end
				break
			end
		end
		if covered then
			pruned = pruned + 1
		else
			cur[TERM] = true
			kept[#kept + 1] = it.dom
		end
	end
	return kept, pruned
end

if _G._KWALL_EXPORT_RULE_HELPERS then
	return {
		prune_subdomain_suffixes = prune_subdomain_suffixes,
		extract_domain = extract_domain,
		is_comment_line = is_comment_line,
		has_colon = has_colon,
	}
end

--fetch rule (multi-source resilient: merges all reachable sources and falls back to backup CDN pool if primary pool is unreachable)
local function fetch_rule(rule_name, rule_type, url, exclude_domain, max_retries, fallback_url)
	local url_list = to_url_list(url, {})
	local total_urls = #url_list
	if total_urls == 0 then
		log(rule_name .. " 更新失败：未配置有效的规则源地址。")
		return 1
	end
	local max_attempts = max_retries or 2
	local rule_dataset = {}
	local ok_urls = 0
	local failed_urls = {}
	local file_tmp = "/tmp/kwall_" .. rule_name .. "_tmp"
	local rule_final_path = rule_path .. "/" .. rule_name
	if max_retries ~= 1 or not fallback_url then
		log(rule_name .. " 开始更新...")
	end

	local can_cond_304 = (total_urls == 1) and fs.access(rule_final_path)
	local last_ok_headers = {}

	for k, v in ipairs(url_list) do
		local current_file = "/tmp/kwall_" .. rule_name .. "_dl" .. k
		local success = false

		for i = 1, max_attempts do
			local return_code, http_code, header = curl(v, current_file, can_cond_304 and rule_final_path or nil)
			if return_code == 0 and tonumber(http_code) == 304 and can_cond_304 then
				api.remove(current_file)
				if api.record_etag_304_ram_hit then
					pcall(api.record_etag_304_ram_hit, rule_name, v)
				end
				log(rule_name .. " 远端未变更 (HTTP 304)，零下载跳过重解析。")
				return 0
			end
			if return_code == 0 and not non_file_check(current_file, header) then
				success = true
				last_ok_headers[v] = header
				break
			end
			api.remove(current_file)
			if i < max_attempts then
				log(string.format("%s 第%d条源响应超时或校验未通过 (HTTP:%s)，正在重试 (%d/%d)...", rule_name, k, tostring(http_code), i + 1, max_attempts))
			end
		end

		if success then
			local added = 0
			local f = io.open(current_file, "r")
			if f then
				local function clean_domain_rule_line(raw_l)
					if not raw_l or raw_l == "" then return "" end
					local l = raw_l:gsub("^%s+", ""):gsub("%s+$", "")
					-- Support modern v2ray-rules-dat `domain:` / `full:` and MetaCubeX Clash text `+.` prefixes,
					-- while preserving colons on `keyword:` / `regexp:` so has_colon() cleanly rejects them.
					l = l:gsub("^domain:", ""):gsub("^full:", ""):gsub("^%+%.?", "")
					return l
				end
				if rule_name == "gfwlist" then
					local raw_gfw = f:read("*all") or ""
					local decode = api.base64Decode(raw_gfw)
					if type(decode) ~= "string" or decode == "" then decode = raw_gfw end
					for line in string.gmatch(decode, "[^\r\n]+") do
						line = clean_domain_rule_line(line)
						if not (is_comment_line(line) or is_ipv4(line) or has_colon(line) or (exclude_domain and check_excluded_domain(line))) then
							local match = extract_domain(line)
							if match and not is_ipv4(match) then
								rule_dataset[match:lower()] = true
								added = added + 1
							end
						end
					end
				else
					for line in f:lines() do
						if rule_type == "domain" then
							line = clean_domain_rule_line(line)
							if not (is_comment_line(line) or is_ipv4(line) or has_colon(line) or (exclude_domain and check_excluded_domain(line))) then
								local match = extract_domain(line)
								if match and not is_ipv4(match) then
									rule_dataset[match:lower()] = true
									added = added + 1
								end
							end
						elseif rule_type == "ip4" then
							local function is_0dot(s)
								return s and s:byte(1) == 48 and s:byte(2) == 46
							end
							if is_ipv4_cidr(line) and not is_0dot(line) then
								rule_dataset[line] = true
								added = added + 1
							end
						elseif rule_type == "ip6" then
							local function is_double_colon_cidr(s)
								if not s or s:byte(1) ~= 58 or s:byte(2) ~= 58 then return false end
								local l = #s
								if l == 2 then return true end
								if l == 3 or s:byte(3) ~= 47 then return false end
								for i = 4, l do
									local b = s:byte(i)
									if b < 48 or b > 57 then return false end
								end
								return true
							end
							if is_ipv6_cidr(line) and not is_double_colon_cidr(line) then
								rule_dataset[line] = true
								added = added + 1
							end
						end
					end
				end
				f:close()
			end
			if added > 0 then
				ok_urls = ok_urls + 1
			else
				failed_urls[#failed_urls + 1] = string.format("#%d (%s)", k, v)
			end
		else
			failed_urls[#failed_urls + 1] = string.format("#%d (%s)", k, v)
		end
		api.remove(current_file)
	end

	local result_list, pruned_cnt
	if rule_type == "domain" then
		result_list, pruned_cnt = prune_subdomain_suffixes(rule_dataset)
	else
		result_list, pruned_cnt = {}, 0
		for line, _ in pairs(rule_dataset) do table.insert(result_list, line) end
	end

	if ok_urls > 0 and #result_list > 0 then
		table.sort(result_list)

		local out = io.open(file_tmp, "w")
		if out then
			for _, line in ipairs(result_list) do out:write(line .. "\n") end
			out:close()
		end

		if #failed_urls > 0 then
			log(string.format("警告：%s 有 %d/%d 条子源不可用已跳过 [%s]，已基于其余 %d 条可用源合并。", rule_name, #failed_urls, total_urls, table.concat(failed_urls, ", "), ok_urls))
		end

		if total_urls == 1 and api.save_http_etag_from_headers then for u_k, hdr_v in pairs(last_ok_headers) do pcall(api.save_http_etag_from_headers, u_k, hdr_v) end end
		local old_md5 = api.md5_file(rule_final_path)
		local new_md5 = api.md5_file(file_tmp)

		if old_md5 ~= new_md5 then
			local nft_ready_file = nil
			if rule_type == "ip4" or rule_type == "ip6" then
				local nft_file = file_tmp .. ".nft"
				local set_name = "kwl_" .. rule_name
				if rule_name == "chnroute" then set_name = "kwl_chn"
				elseif rule_name == "chnroute6" then set_name = "kwl_chn6" end

				local addr_type = (rule_type == "ip4") and "ipv4_addr" or "ipv6_addr"
				if gen_cache(set_name, addr_type, file_tmp, nft_file) then
					nft_ready_file = nft_file
				else
					api.remove(nft_file)
				end
			end
			local ok_main = safe_install_flash_file(file_tmp, rule_final_path, rule_name, false)
			if not ok_main then
				if nft_ready_file then api.remove(nft_ready_file) end
				return 1
			end
			if nft_ready_file then
				if not safe_install_flash_file(nft_ready_file, rule_final_path .. ".nft", rule_name .. ".nft", false) then
					api.remove(rule_final_path .. ".nft")
				end
			end
			reboot = 1
			changed_rules[rule_name] = true
			if pruned_cnt and pruned_cnt > 0 then
				log(string.format("%s 更新成功，总规则数 %d 条（已自动剪枝父域覆盖的冗余子域名 %d 条）。", rule_name, #result_list, pruned_cnt))
			else
				log(string.format("%s 更新成功，总规则数 %d 条。", rule_name, #result_list))
			end
		else
			log(rule_name .. " 版本一致，无需更新。")
			api.remove(file_tmp)
		end
	else
		local fb_list = to_url_list(fallback_url, {})
		if #fb_list > 0 then
			api.remove(file_tmp)
			log(string.format("警告：%s 主数据源暂不可达，正在自动切换至备用数据源重试...", rule_name))
			return fetch_rule(rule_name, rule_type, fb_list, exclude_domain, 1, nil)
		end
		log(string.format("%s 更新失败：全部 %d 条规则源均无法获取有效规则，已保留本地旧文件。", rule_name, total_urls))
		api.remove(file_tmp)
		return 1
	end
	return 0
end

local function fetch_geofile(geo_name, geo_type, url, quiet_on_fail)
	local tmp_path = "/tmp/kwall_" .. geo_name
	local asset_path = asset_location .. geo_name
	local down_filename = tostring(url or ""):match("^.*/([^/?#]+)")
	local sha_url = (down_filename and down_filename ~= "")
		and url:gsub((down_filename:gsub("(%W)", "%%%1")), down_filename .. ".sha256sum")
		or nil
	local sha_path = tmp_path .. ".sha256sum"

	local function fail_msg(msg)
		api.remove(tmp_path)
		api.remove(sha_path)
		if not quiet_on_fail then
			log(msg)
		end
		return 1
	end

	local digest
	local sha_verify = (sha_url ~= nil) and (select(1, curl(sha_url, sha_path)) == 0)
	if sha_verify then
		local f = io.open(sha_path, "r")
		if f then
			local content = f:read("*l")
			f:close()
			local hash = content and content:match("^(%x+)%s")
			if hash and #hash == 64 then
				digest = "sha256:" .. hash
			end
		end
		api.remove(sha_path)
		if not digest then
			return fail_msg(geo_type .. " SHA256 校验信息无效，更新失败。")
		end
		if fs.access(asset_path) and api.verify_sha256(asset_path, digest) then
			log(geo_type .. " 版本一致，无需更新。")
			return 0
		end
	end

	local sret_tmp, geo_http_code, header = curl(url, tmp_path, (not sha_verify and fs.access(asset_path)) and asset_path or nil)
	if sret_tmp == 0 and tonumber(geo_http_code) == 304 and fs.access(asset_path) then
		api.remove(tmp_path)
		if api.record_etag_304_ram_hit then
			pcall(api.record_etag_304_ram_hit, geo_type, url)
		end
		log(geo_type .. " 远端未变更 (HTTP 304)，无需更新。")
		return 0
	end
	if sret_tmp == 0 and non_file_check(tmp_path, header) then
		api.remove(tmp_path)
		local _dummy
		sret_tmp, _dummy, header = curl(url, tmp_path)
		if sret_tmp == 0 and non_file_check(tmp_path, header) then
			sret_tmp = 1
		end
	end
	if sret_tmp == 0 then
		local q_bak = api.util.shellquote(backup_path)
		local q_dir = api.util.shellquote(asset_location)
		local q_asset = api.util.shellquote(asset_path)
		local q_tmp = api.util.shellquote(tmp_path)
		if sha_verify then
			if api.verify_sha256(tmp_path, digest) then
				if fs.access(asset_path) then
					sys.call(string.format("mkdir -p %s && cp -f %s %s", q_bak, q_asset, q_bak))
				end
				local ok_inst, mode_inst = safe_install_flash_file(tmp_path, asset_path, geo_type, true)
				if not ok_inst then
					return 1
				end
				reboot = 1
				changed_rules[geo_type] = true
				if mode_inst == "ok" and api.save_http_etag_from_headers then pcall(api.save_http_etag_from_headers, url, header) end
				log(geo_type .. " 更新成功。")
			else
				return fail_msg(geo_type .. " SHA256 校验未通过，更新失败。")
			end
		else
			if not validate_geo_file(tmp_path, geo_type) then
				return fail_msg(geo_type .. " 文件格式校验错误，更新失败。")
			end
			local cur_asset = fs.access(asset_path) and asset_path or (fs.access(tmpfs_asset_dir .. geo_name) and (tmpfs_asset_dir .. geo_name) or nil)
			if cur_asset and sys.call(string.format("cmp -s %s %s", q_tmp, api.util.shellquote(cur_asset))) == 0 then
				api.remove(tmp_path)
				log(geo_type .. " 版本一致，无需更新。")
				return 0
			end
			if cur_asset then
				sys.call(string.format("mkdir -p %s && cp -f %s %s", q_bak, api.util.shellquote(cur_asset), q_bak))
			end
			local ok_inst, mode_inst = safe_install_flash_file(tmp_path, asset_path, geo_type, true)
			if not ok_inst then
				return 1
			end
			reboot = 1
			changed_rules[geo_type] = true
			if mode_inst == "ok" and api.save_http_etag_from_headers then pcall(api.save_http_etag_from_headers, url, header) end
			log(geo_type .. " 更新成功。")
		end
	else
		return fail_msg(geo_type .. " 更新失败，所有内置数据源均暂不可达。")
	end
	return 0
end

local function fetch_geofile_candidates(geo_name, geo_type, candidates)
	local list = to_url_list(candidates, {})
	for idx, cand in ipairs(list) do
		local is_last = (idx == #list)
		if fetch_geofile(geo_name, geo_type, cand, not is_last) == 0 then
			return 0
		end
		if not is_last then
			log(string.format("警告：%s 第%d条内置源暂不可达，自动切换下一备用源重试...", geo_type, idx))
		end
	end
	return 1
end

local function fetch_gfwlist()
	fetch_rule("gfwlist", "domain", BUILTIN_RULE_SOURCES.gfwlist_primary, true, 2, BUILTIN_RULE_SOURCES.gfwlist_fallback)
end

local function fetch_chnroute()
	fetch_rule("chnroute", "ip4", BUILTIN_RULE_SOURCES.chnroute_primary, false, 2, BUILTIN_RULE_SOURCES.chnroute_fallback)
end

local function fetch_chnroute6()
	fetch_rule("chnroute6", "ip6", BUILTIN_RULE_SOURCES.chnroute6_primary, false, 2, nil)
end

local function fetch_chnlist()
	fetch_rule("chnlist", "domain", BUILTIN_RULE_SOURCES.chnlist_primary, false, 2, BUILTIN_RULE_SOURCES.chnlist_fallback)
end

local function fetch_geosite()
	fetch_geofile_candidates("geosite.dat", "geosite", BUILTIN_RULE_SOURCES.geosite_candidates)
end

local sched_gfwlist = uci_get("@global_rules[0]", "gfwlist_update") or "1"
local sched_chnroute = uci_get("@global_rules[0]", "chnroute_update") or "1"
local sched_chnroute6 = uci_get("@global_rules[0]", "chnroute6_update") or "1"
local sched_chnlist = uci_get("@global_rules[0]", "chnlist_update") or "1"
local sched_geosite = uci_get("@global_rules[0]", "geosite_update") or "0"

if arg2 then
	string.gsub(arg2, '[^' .. "," .. ']+', function(w)
		if w == "gfwlist" then
			gfwlist_update = "1"
		end
		if w == "chnroute" then
			chnroute_update = "1"
		end
		if w == "chnroute6" then
			chnroute6_update = "1"
		end
		if w == "chnlist" then
			chnlist_update = "1"
		end
		if w == "geosite" then
			geosite_update = "1"
		end
	end)
else
	gfwlist_update = sched_gfwlist
	chnroute_update = sched_chnroute
	chnroute6_update = sched_chnroute6
	chnlist_update = sched_chnlist
	geosite_update = sched_geosite
end
if gfwlist_update == "0" and chnroute_update == "0" and chnroute6_update == "0" and chnlist_update == "0" and geosite_update == "0" then
	append_rule_log("未勾选需要更新的规则项。")
	write_rule_state("warn")
	update_lock:close()
	return
end

log("开始更新规则...")
local function safe_call(func, err_msg)
	xpcall(func, function(e)
		log(e)
		log(debug.traceback())
		log(err_msg)
	end)
end

local function remove_tmp_geofile(name)
	api.remove("/tmp/kwall_" .. name .. ".dat")
	api.remove("/tmp/kwall_" .. name .. ".dat.sha256sum")
end

if gfwlist_update == "1" then
	safe_call(fetch_gfwlist, "更新gfwlist发生错误...")
end

if chnroute_update == "1" then
	safe_call(fetch_chnroute, "更新chnroute发生错误...")
end

if chnroute6_update == "1" then
	safe_call(fetch_chnroute6, "更新chnroute6发生错误...")
end

if chnlist_update == "1" then
	safe_call(fetch_chnlist, "更新chnlist发生错误...")
end

if geosite_update == "1" then
	log("geosite 开始更新...")
	safe_call(fetch_geosite, "更新geosite发生错误...")
	remove_tmp_geofile("geosite")
end

local function custom_lists_reference_geosite()
	for _, fn in ipairs({ "direct_host", "proxy_host", "block_host" }) do
		local content = fs.readfile("/etc/" .. appname .. "/rules/" .. fn) or ""
		for line in content:gmatch("[^\r\n]+") do
			local s = api.trim((line or ""):gsub("#.*$", ""))
			if s ~= "" and s:find("^geosite[/:]") then
				return true
			end
		end
	end
	local found_uci_gs = false
	uci:foreach(appname, "simple_shunt_rule", function(r)
		if found_uci_gs or r.enabled == "0" then return end
		local dlist = type(r.domains) == "table" and r.domains or (type(r.domains) == "string" and { r.domains } or {})
		for _, item in ipairs(dlist) do
			for line in tostring(item or ""):gmatch("[^\r\n,;]+") do
				local s = api.trim(line:gsub("#.*$", ""))
				if s ~= "" and s:find("^geosite[/:]") then
					found_uci_gs = true
					return false
				end
			end
		end
	end)
	return found_uci_gs
end

local function inspect_runtime_rule_consumers()
	local global_en = (uci_get("@global[0]", "enabled") == "1")
	local any_socks_en = false
	local uses_legacy_lists = false
	local uses_hybrid_geosite = false

	local function check_node_id(nid, is_transparent)
		if not nid or nid == "" or nid == "nil" then return end
		local n = uci_get(nid)
		if type(n) == "table" and n[".type"] == "socks" and n.node then
			n = uci_get(n.node)
		end
		if type(n) ~= "table" then return end
		if n.protocol == "_shunt" then
			if is_transparent and n.simple_takeover == "0" then
				uses_legacy_lists = true
				uses_hybrid_geosite = true
			end
		elseif is_transparent then
			uses_legacy_lists = true
		end
	end

	if global_en then
		check_node_id(uci_get("@global[0]", "node"), true)
	end

	uci_foreach("socks", function(s)
		if s.enabled == "1" and s.node and s.node ~= "" then
			any_socks_en = true
			check_node_id(s.node, false)
		end
	end)

	local live_cache = (api.get_cache_var("ENABLED_DEFAULT_ACL") == "1")
		or ((api.get_cache_var("GLOBAL_SOCKS_server") or "") ~= "")
	return {
		service_active = global_en or any_socks_en or live_cache,
		uses_legacy_lists = uses_legacy_lists,
		uses_chinadns_geosite = uses_hybrid_geosite or (uses_legacy_lists and custom_lists_reference_geosite()),
	}
end

local function try_hot_reload_nft_chnsets()
	if not api.is_finded("fw4") then return false end
	if changed_rules.chnroute then
		local nft4 = rule_path .. "/chnroute.nft"
		if not fs.access(nft4) then return false end
		if sys.call("nft list set inet kwall kwl_chn_static >/dev/null 2>&1") == 0 then
			if sys.call('{ echo "flush set inet kwall kwl_chn_static"; cat ' .. api.util.shellquote(nft4) .. '; } | nft -f - >/dev/null 2>&1') ~= 0 then
				return false
			end
		end
	end
	if changed_rules.chnroute6 then
		local nft6 = rule_path .. "/chnroute6.nft"
		if not fs.access(nft6) then return false end
		if sys.call("nft list set inet kwall kwl_chn6_static >/dev/null 2>&1") == 0 then
			if sys.call('{ echo "flush set inet kwall kwl_chn6_static"; cat ' .. api.util.shellquote(nft6) .. '; } | nft -f - >/dev/null 2>&1') ~= 0 then
				return false
			end
		end
	end
	return true
end

local need_service_restart = false
if reboot == 1 and not is_auto_sync then
	local rt = inspect_runtime_rule_consumers()
	local need_dns_or_core_reload = false
	if rt.uses_legacy_lists and (changed_rules.gfwlist or changed_rules.chnlist) then
		need_dns_or_core_reload = true
	end
	if rt.uses_chinadns_geosite and changed_rules.geosite then
		need_dns_or_core_reload = true
	end

	if not rt.service_active then
		uci_set("@global[0]", "flush_set", "1")
		uci_save(true)
		log("规则已写入磁盘，当前服务未启动，下次启动时将自动生效。")
	elseif not need_dns_or_core_reload then
		local chn_changed = (changed_rules.chnroute or changed_rules.chnroute6) and true or false
		local hot_nft_ok = true
		if chn_changed then
			hot_nft_ok = try_hot_reload_nft_chnsets()
		end
		if not hot_nft_ok and rt.uses_legacy_lists then
			need_service_restart = true
			uci_set("@global[0]", "flush_set", "1")
			uci_save(true)
			log("检测到中国大陆 IP 规则更新，正在重载服务应用新规则。")
		elseif chn_changed and hot_nft_ok then
			log("已通过 nftables 原子热刷新内核中国大陆 IP 集合，无需重启代理服务（零断流）。")
		elseif not rt.uses_legacy_lists then
			log("当前运行于 Sing-Box 简洁分流全接管模式，新规则已静默落盘预备，无需重启代理服务（零断流）。")
		else
			log("新规则已静默更新落盘，当前运行模式无需重启服务。")
		end
	else
		need_service_restart = true
		uci_set("@global[0]", "flush_set", "1")
		uci_save(true)
		log("检测到当前生效的分流规则变更，正在重载服务应用新规则。")
	end
end

do
	local ok_su, simple_util = pcall(require, "luci.kwall.util_simple_shunt")
	if ok_su and simple_util and simple_util.CLASH_RULESET_MANIFEST and fs.access(simple_util.CLASH_RULESET_MANIFEST) then
		local ok_m, manifest = pcall(api.jsonc.parse, fs.readfile(simple_util.CLASH_RULESET_MANIFEST) or "")
		if ok_m and type(manifest) == "table" and next(manifest) ~= nil then
			-- Keep only Clash rule-set URLs still referenced by simple_shunt_rule
			local active_urls = {}
			uci_foreach("simple_shunt_rule", function(r)
				for _, u in ipairs(simple_util.to_array(r.rule_set_urls)) do
					local cu = api.trim(u)
					if cu ~= "" then active_urls[cu] = true end
				end
			end)
			local refreshed = 0
			local stale_urls = {}
			for raw_u, _ in pairs(manifest) do
				if active_urls[raw_u] then
					simple_util.ensure_clash_ruleset_cached(raw_u, raw_u, false, true)
					refreshed = refreshed + 1
				else
					stale_urls[#stale_urls + 1] = raw_u
				end
			end
			if #stale_urls > 0 then
				local ok_m2, latest_m = pcall(api.jsonc.parse, fs.readfile(simple_util.CLASH_RULESET_MANIFEST) or "")
				if ok_m2 and type(latest_m) == "table" then
					for _, su in ipairs(stale_urls) do
						local meta = latest_m[su]
						if type(meta) == "table" and type(meta.path) == "string" and meta.path ~= "" then
							local stem = meta.path:gsub("%.srs$", ""):gsub("%.json$", "")
							api.remove(meta.path, stem .. ".srs", stem .. ".json")
						end
						latest_m[su] = nil
					end
					fs.writefile(simple_util.CLASH_RULESET_MANIFEST, api.jsonc.stringify(latest_m))
				end
			end
			if refreshed > 0 then
				log(string.format("已同步刷新 %d 个 Clash 格式远程分流规则集缓存。", refreshed))
			end
		end
	end
end

log("规则更新完毕...\n")
write_rule_state(rule_had_error and "error" or (rule_had_warn and "warn" or "ok"))
if api.append_cron_ledger and (not is_auto_sync or reboot == 1 or rule_had_error) then
	local r_dur_ms = math.max(1, ((api.read_monotonic_ms and api.read_monotonic_ms()) or ((os.time() or 0) * 1000)) - rule_t0_ms)
	local r_st = rule_had_error and "error" or (rule_had_warn and "warn" or (reboot == 1 and "ok" or "unchanged"))
	local chg_list = {}
	for k, v in pairs(changed_rules or {}) do
		if v then chg_list[#chg_list + 1] = tostring(k) end
	end
	table.sort(chg_list)
	local r_sum = rule_had_error and "部分规则拉取或校验失败，已保留本地旧缓存"
		or (reboot == 1 and ("检测到新版本并完成更新" .. (#chg_list > 0 and (" (" .. table.concat(chg_list, ", ") .. ")") or ""))
		or "所有已启用规则集均为最新版本（304 / 无变动）")
	pcall(api.append_cron_ledger, {
		ts = os.time() or 0,
		task = "rule",
		trigger = (arg3 == "cron") and "cron" or (is_auto_sync and "auto" or "manual"),
		target = "分流规则集",
		duration_ms = r_dur_ms,
		status = r_st,
		summary = r_sum,
	})
end
if rule_had_error then
	pcall(api.record_logbook_event, "rule.update", "error", "rules", "部分分流规则集拉取或校验失败，已保留本地旧版本规则继续运行。", false)
elseif reboot == 1 then
	pcall(api.record_logbook_event, "rule.update", "info", "rules", "分流规则集检测到新版本并已完成热更新替换。", false)
else
	pcall(api.record_logbook_recovery, "rule.update", "rules", "分流规则集拉取已恢复正常（当前均为最新版本）。")
end

local has_any_scheduled = (sched_gfwlist == "1" or sched_chnroute == "1" or sched_chnroute6 == "1" or sched_chnlist == "1" or sched_geosite == "1")
local covers_all_scheduled = has_any_scheduled
	and (gfwlist_update == "1" or sched_gfwlist ~= "1")
	and (chnroute_update == "1" or sched_chnroute ~= "1")
	and (chnroute6_update == "1" or sched_chnroute6 ~= "1")
	and (chnlist_update == "1" or sched_chnlist ~= "1")
	and (geosite_update == "1" or sched_geosite ~= "1")
if not is_auto_sync and covers_all_scheduled then
	local sync_st = rule_had_error and "fail"
		or (rule_had_warn and "warn" or (reboot == 1 and "ok" or "unchanged"))
	write_rule_sync_marker(sync_st)
end

update_lock:close()
if need_service_restart then
	local action = arg3 == "cron" and " cron" or ""
	sys.call("(/etc/init.d/kwall restart" .. action .. ") </dev/null >/dev/null 2>&1 &")
end
