local api = require "luci.kwall.api"

local var = api.get_args(arg)
local FLAG = var["-FLAG"] or "default"
local LISTEN_PORT = var["-LISTEN_PORT"]
local DNS_LOCAL = var["-DNS_LOCAL"]
local DNS_TRUST = var["-DNS_TRUST"]
local USE_DIRECT_LIST = var["-USE_DIRECT_LIST"]
local USE_PROXY_LIST = var["-USE_PROXY_LIST"]
local USE_BLOCK_LIST = var["-USE_BLOCK_LIST"]
local GFWLIST = var["-GFWLIST"]
local CHNLIST = var["-CHNLIST"]
local NO_IPV6_TRUST = var["-NO_IPV6_TRUST"]
local DEFAULT_MODE = var["-DEFAULT_MODE"]
local DEFAULT_TAG = var["-DEFAULT_TAG"]
local NO_LOGIC_LOG = var["-NO_LOGIC_LOG"]
local NODE = var["-NODE"]
local FILTER_HTTPS = var["-FILTER_HTTPS"]
local LOG_FILE = var["-LOG_FILE"]
local RETURNHOME = var["-RETURNHOME"]

local sys = api.sys
local fs = api.fs
local jsonc = api.jsonc
local datatypes = api.datatypes

local TMP_PATH = api.TMP_PATH
local RULES_PATH = "/usr/share/kwall/rules"
local USER_RULES_PATH = "/etc/kwall/rules"
local CACHE_RULES_PATH = api.CACHE_PATH .. "/user_rules"
local FLAG_PATH = TMP_PATH .. "/acl/" .. FLAG
local config_lines = {}
local tmp_lines = {}
local IS_SHUNT_NODE = api.uci_get_c(NODE, "protocol") == "_shunt"
local IS_RETURNHOME = (RETURNHOME == "1") or (RETURNHOME ~= "0" and ((CHNLIST == "proxy") or (FLAG == "default" and api.is_returnhome_mode())))

local function log(...)
	if NO_LOGIC_LOG == "1" then
		return
	end
	api.log(...)
end

local function is_file_nonzero(path)
	if path and #path > 1 and (fs.stat(path, "size") or 0) > 0 then
		return true
	end
	return false
end

local function file_sig(path)
	if not path then return "none" end
	local st = fs.stat(path)
	if not st then return "missing" end
	return tostring(st.size or 0) .. ":" .. tostring(st.mtime or 0)
end

local function insert_unique(dest_table, value, lookup_table)
	if not lookup_table[value] then
		table.insert(dest_table, value)
		lookup_table[value] = true
	end
end

local function merge_array(array1, array2)
	for i, line in ipairs(array2) do
		table.insert(array1, #array1 + 1, line)
	end
end

local function insert_array_after(array1, array2, target)
	for i, line in ipairs(array1) do
		if line == target then
			for j = 1, #array2 do
				table.insert(array1, i + j, array2[j])
			end
			return
		end
	end
	merge_array(array1, array2)
end

local function get_geosite_dat_path()
	local dir = api.uci_get_c("@global_rules[0]", "v2ray_location_asset") or "/usr/share/v2ray/"
	if dir:sub(-1) ~= "/" then dir = dir .. "/" end
	local p = dir .. "geosite.dat"
	if is_file_nonzero(p) then return p end
	if is_file_nonzero("/tmp/etc/kwall_assets/geosite.dat") then return "/tmp/etc/kwall_assets/geosite.dat" end
	if is_file_nonzero("/usr/share/v2ray/geosite.dat") then return "/usr/share/v2ray/geosite.dat" end
	return nil
end

-- Extract domain/full entries for requested geosite:<name>[@attr] tags from geosite.dat or cached Sing-Box .srs
local function expand_geosite_tags(specs, dest_table, lookup_table, per_spec_out)
	if not specs or #specs == 0 then return end
	local wanted_by_code = {}
	for _, raw in ipairs(specs) do
		local raw_key = raw:lower()
		if per_spec_out and not per_spec_out[raw_key] then
			per_spec_out[raw_key] = { list = {}, seen = {} }
		end
		local code, attr = raw_key:match("^([^@]+)@(.+)$")
		if not code then code = raw_key end
		code = api.trim(code)
		if code ~= "" then
			local attr_neg = false
			if attr then
				attr = api.trim(attr)
				if attr:sub(1, 1) == "!" then
					attr_neg = true
					attr = attr:sub(2)
				end
			end
			if not wanted_by_code[code] then wanted_by_code[code] = {} end
			table.insert(wanted_by_code[code], { raw = raw, raw_key = raw_key, attr = attr, attr_neg = attr_neg, matched = false })
		end
	end
	local function record_hit(r, clean)
		if per_spec_out then
			local bucket = per_spec_out[r.raw_key]
			if bucket then
				insert_unique(bucket.list, clean, bucket.seen)
			end
		end
		if dest_table and lookup_table then
			insert_unique(dest_table, clean, lookup_table)
		end
		r.matched = true
	end

	local dat_path = get_geosite_dat_path()
	if dat_path then
		local file = io.open(dat_path, "rb")
		if file then
			local size = file:seek("end") or 0
			file:seek("set", 0)
			local pos = 0
			local function read_varint(limit)
				local val, factor = 0, 1
				for i = 1, 10 do
					if pos >= limit then return nil end
					local b = file:read(1)
					if not b then return nil end
					local byte = b:byte()
					pos = pos + 1
					val = val + (byte % 128) * factor
					if byte < 128 then return val end
					factor = factor * 128
				end
				return nil
			end
			local function skip_bytes(n, limit)
				if n < 0 or pos + n > limit then return false end
				pos = pos + n
				return file:seek("set", pos) ~= nil
			end
			local function read_str(n, limit)
				if n < 0 or pos + n > limit then return nil end
				if n == 0 then return "" end
				local s = file:read(n)
				if not s or #s ~= n then return nil end
				pos = pos + n
				return s
			end
			local function skip_wire(wire, limit)
				if wire == 0 then
					return read_varint(limit) ~= nil
				elseif wire == 1 then
					return skip_bytes(8, limit)
				elseif wire == 2 then
					local l = read_varint(limit)
					return l ~= nil and skip_bytes(l, limit)
				elseif wire == 5 then
					return skip_bytes(4, limit)
				end
				return false
			end
			local function parse_attr_key(end_pos)
				local akey = nil
				while pos < end_pos do
					local tag = read_varint(end_pos)
					if not tag then return nil end
					local field, wire = math.floor(tag / 8), tag % 8
					if field == 1 and wire == 2 then
						local l = read_varint(end_pos)
						if not l then return nil end
						akey = read_str(l, end_pos)
					else
						if not skip_wire(wire, end_pos) then return nil end
					end
				end
				return akey and akey:lower() or nil
			end
			local function parse_domain_msg(end_pos)
				local dtype, dval, attrs = 0, nil, nil
				while pos < end_pos do
					local tag = read_varint(end_pos)
					if not tag then return nil end
					local field, wire = math.floor(tag / 8), tag % 8
					if field == 1 and wire == 0 then
						dtype = read_varint(end_pos) or 0
					elseif field == 2 and wire == 2 then
						local l = read_varint(end_pos)
						if not l then return nil end
						dval = read_str(l, end_pos)
					elseif field == 3 and wire == 2 then
						local l = read_varint(end_pos)
						if not l or pos + l > end_pos then return nil end
						local k = parse_attr_key(pos + l)
						if k then
							attrs = attrs or {}
							attrs[k] = true
						end
					else
						if not skip_wire(wire, end_pos) then return nil end
					end
				end
				return dtype, dval, attrs
			end

			while pos < size do
				local tag = read_varint(size)
				if not tag then break end
				local field, wire = math.floor(tag / 8), tag % 8
				if field == 1 and wire == 2 then
					local entry_len = read_varint(size)
					if not entry_len or pos + entry_len > size then break end
					local entry_end = pos + entry_len
					local ctag = read_varint(entry_end)
					if ctag and math.floor(ctag / 8) == 1 and (ctag % 8) == 2 then
						local clen = read_varint(entry_end)
						local ccode = clen and read_str(clen, entry_end) or nil
						local reqs = ccode and wanted_by_code[ccode:lower()] or nil
						if reqs then
							while pos < entry_end do
								local etag = read_varint(entry_end)
								if not etag then break end
								local ef, ew = math.floor(etag / 8), etag % 8
								if ef == 2 and ew == 2 then
									local dlen = read_varint(entry_end)
									if not dlen or pos + dlen > entry_end then break end
									local dtype, dval, attrs = parse_domain_msg(pos + dlen)
									if (dtype == 2 or dtype == 3) and dval and dval ~= "" then
										for _, r in ipairs(reqs) do
											local ok_attr = true
											if r.attr and r.attr ~= "" then
												local has_a = (attrs ~= nil and attrs[r.attr] == true)
												if r.attr_neg then
													ok_attr = not has_a
												else
													ok_attr = has_a
												end
											end
											if ok_attr then
												local clean = api.get_std_domain(dval:lower())
												if clean ~= "" and not clean:find("#") and not clean:find(":") then
													record_hit(r, clean)
												end
											end
										end
									end
								else
									if not skip_wire(ew, entry_end) then break end
								end
							end
						end
					end
					pos = entry_end
					if not file:seek("set", pos) then break end
				else
					if not skip_wire(wire, size) then break end
				end
			end
			file:close()
		end
	end

	-- Fallback to cached Sing-Box .srs rule-sets if geosite.dat was unavailable or missed a tag
	local sb_bin = api.finded_com("sing-box")
	if sb_bin then
		for code, reqs in pairs(wanted_by_code) do
			for _, r in ipairs(reqs) do
				if not r.matched then
					local candidates = {}
					if r.attr and r.attr ~= "" then
						if r.attr_neg then
							candidates[#candidates + 1] = (code .. "@!" .. r.attr):gsub("[^%w%.%_%-!@]", "_")
							if r.attr == "cn" then
								candidates[#candidates + 1] = (code .. "-!cn"):gsub("[^%w%.%_%-!@]", "_")
							end
						else
							candidates[#candidates + 1] = (code .. "@" .. r.attr):gsub("[^%w%.%_%-!@]", "_")
						end
					else
						candidates[#candidates + 1] = code:gsub("[^%w%.%_%-!@]", "_")
					end
					for _, cname in ipairs(candidates) do
						local srs_path = "/etc/kwall/rules_cache/geosite_" .. cname .. ".srs"
						if not is_file_nonzero(srs_path) then
							local builtin_srs = "/usr/share/sing-box/geosite-" .. cname .. ".srs"
							if is_file_nonzero(builtin_srs) then srs_path = builtin_srs end
						end
						if is_file_nonzero(srs_path) then
							local tmp_json = TMP_PATH .. "/srs_dec_" .. cname .. "_" .. tostring(os.time()) .. "_" .. api.gen_random_char(4) .. ".json"
							local rc = sys.call(string.format("%s rule-set decompile %s -o %s >/dev/null 2>&1", api.util.shellquote(sb_bin), api.util.shellquote(srs_path), api.util.shellquote(tmp_json)))
							if rc == 0 and is_file_nonzero(tmp_json) then
								local parsed = jsonc.parse(fs.readfile(tmp_json) or "")
								api.remove(tmp_json)
								if parsed and type(parsed.rules) == "table" then
									for _, rl in ipairs(parsed.rules) do
										for _, key in ipairs({ "domain", "domain_suffix" }) do
											if type(rl[key]) == "table" then
												for _, dv in ipairs(rl[key]) do
													local clean = api.get_std_domain(tostring(dv):lower():gsub("^%.", ""))
													if clean ~= "" and not clean:find("#") and not clean:find(":") then
														record_hit(r, clean)
													end
												end
											elseif type(rl[key]) == "string" then
												local clean = api.get_std_domain(rl[key]:lower():gsub("^%.", ""))
												if clean ~= "" and not clean:find("#") and not clean:find(":") then
													record_hit(r, clean)
												end
											end
										end
									end
								end
								break
							end
							api.remove(tmp_json)
						end
					end
				end
				if not r.matched then
					log(string.format("  * 自定义列表 geosite:%s 未找到本地规则库(geosite.dat 或已缓存 .srs)，已跳过", r.raw))
				end
			end
		end
	end
end

local _crl_memo = {}
local function get_memo_custom_rule_lists(simple_util, eff_rh)
	local k = eff_rh and "1" or "0"
	if not _crl_memo[k] then
		_crl_memo[k] = (simple_util and simple_util.load_custom_rule_lists) and simple_util.load_custom_rule_lists(eff_rh) or {}
	end
	return _crl_memo[k]
end

local function compile_user_domain_list(rule_basename, filter_stock_in_rh)
	local ok_su, simple_util = pcall(require, "luci.kwall.util_simple_shunt")
	if ok_su and simple_util and simple_util.ensure_user_rule_files_migrated then
		simple_util.ensure_user_rule_files_migrated(false)
	end
	local eff_rh = (filter_stock_in_rh and IS_RETURNHOME) and true or false
	local cache_base = CACHE_RULES_PATH .. "/" .. rule_basename .. (eff_rh and "_rh" or "")
	local sig_path = cache_base .. ".sig"
	local ok_path = cache_base .. "_ok"

	local src_tokens = {}
	if ok_su and simple_util and simple_util.load_custom_rule_lists then
		local crl = get_memo_custom_rule_lists(simple_util, eff_rh)
		if rule_basename == "block_host" then
			src_tokens = crl.block_domains or {}
		elseif rule_basename == "direct_host" then
			src_tokens = crl.direct_domains or {}
		elseif rule_basename == "proxy_host" then
			for _, t in ipairs(crl.promoted_proxy_domains or {}) do src_tokens[#src_tokens + 1] = t end
			for _, t in ipairs(crl.user_proxy_domains or {}) do src_tokens[#src_tokens + 1] = t end
			for _, t in ipairs(crl.stock_proxy_domains or {}) do src_tokens[#src_tokens + 1] = t end
		end
	end
	local raw_tokens_blob = table.concat(src_tokens, "\n")
	local tokens_digest = (api.md5_string and api.md5_string(raw_tokens_blob)) or (tostring(#src_tokens) .. ":" .. tostring(#raw_tokens_blob))
	local cur_sig = table.concat({
		"r76_uci_crl",
		tokens_digest,
		file_sig(get_geosite_dat_path()),
		eff_rh and "rh1" or "rh0"
	}, "|")

	if fs.access(ok_path) and fs.access(sig_path) and (fs.readfile(sig_path) == cur_sig) then
		return cache_base
	end
	api.remove(cache_base, ok_path, sig_path)

	local domains, lookup = {}, {}
	local geosite_specs, geosite_seen = {}, {}
	for _, tok in ipairs(src_tokens) do
		local line = api.trim(tok or "")
		if line ~= "" then
			local gs = line:match("^geosite[/:](.+)$")
			if gs then
				gs = api.trim(gs)
				if gs ~= "" and not geosite_seen[gs:lower()] then
					geosite_seen[gs:lower()] = true
					geosite_specs[#geosite_specs + 1] = gs
				end
			elseif line:find("^keyword:") or line:find("^regexp:") then
				-- ChinaDNS-NG group-dnl supports domain suffix entries only
			else
				line = line:gsub("^domain:", ""):gsub("^full:", ""):gsub("^%*%.", "")
				local std = api.get_std_domain(line)
				if std ~= "" and not std:find("#") and not std:find(":") then
					insert_unique(domains, std, lookup)
				end
			end
		end
	end

	if #geosite_specs > 0 then
		expand_geosite_tags(geosite_specs, domains, lookup)
	end

	if #domains > 0 then
		local f_out = io.open(cache_base, "w")
		if f_out then
			for i = 1, #domains do
				f_out:write(domains[i] .. "\n")
			end
			f_out:close()
		end
	end
	fs.writefile(sig_path, cur_sig)
	fs.writefile(ok_path, "1")
	return cache_base
end

fs.mkdirr(FLAG_PATH)
fs.mkdirr(CACHE_RULES_PATH)

local setflag = "inet@kwall@"

local only_global = (DEFAULT_MODE == "proxy" and CHNLIST == "0" and GFWLIST == "0") and 1

config_lines = {
	LOG_FILE ~= "/dev/null" and "verbose" or "",
	"bind-addr ::",
	"bind-port " .. LISTEN_PORT,
	"china-dns " .. DNS_LOCAL,
	"trust-dns " .. DNS_TRUST,
	tonumber(FILTER_HTTPS) == 1 and "filter-qtype 65" or ""
}

for i = 1, 7 do
	table.insert(config_lines, "#--" .. i)
end

--自定义规则组，后声明的组具有更高优先级
--屏蔽列表（汇总自定义屏蔽与非接管分流黑洞域名，统一挂载至单个 group null）
local block_dnl_files = {}
if USE_BLOCK_LIST == "1" then
	local file_block_host = compile_user_domain_list("block_host", false)
	if is_file_nonzero(file_block_host) then
		block_dnl_files[#block_dnl_files + 1] = file_block_host
	end
end

--始终用直连DNS解析节点域名
local file_vpslist = TMP_PATH .. "/vpslist"
if not is_file_nonzero(file_vpslist) then
	local f_out = io.open(file_vpslist, "w")
	if f_out then
		local written_domains = {}
		local function process_address(address)
			address = (address or ""):lower()
			if api.vps_domain_exclude(address) then return end
			if datatypes.hostname(address) and not written_domains[address] then
				f_out:write(address .. "\n")
				written_domains[address] = true
			end
		end
		api.uci_foreach_c("nodes", function(t)
			process_address(t.address)
			process_address(t.download_address)
			process_address(t.override_address)
		end)
		f_out:close()
	end
end
if is_file_nonzero(file_vpslist) then
	tmp_lines = {
		"group vpslist",
		"group-dnl " .. file_vpslist,
		"group-upstream " .. DNS_LOCAL
	}
	local BYPASS_NODE = api.uci_get_c("@global_other[0]", "bypass_node") or "1"
	if BYPASS_NODE ~= "0" then
		local sets = {
			setflag .. "kwl_vps",
			setflag .. "kwl_vps6"
		}
		table.insert(tmp_lines, "group-ipset " .. table.concat(sets, ","))
	end
	insert_array_after(config_lines, tmp_lines, "#--7")
	log(string.format("  - 节点列表中的域名(vpslist)：%s", DNS_LOCAL or "默认"))
end

--直连（白名单）列表
local compiled_direct_set = nil
if USE_DIRECT_LIST == "1" then
	local file_direct_host = compile_user_domain_list("direct_host", true)
	if is_file_nonzero(file_direct_host) then
		compiled_direct_set = {}
		local fd = io.open(file_direct_host, "r")
		if fd then
			for dline in fd:lines() do
				local dl = api.trim(dline or ""):lower()
				if dl ~= "" then compiled_direct_set[dl] = true end
			end
			fd:close()
		end
		local sets = {
			setflag .. "kwl_white",
			setflag .. "kwl_white6"
		}
		tmp_lines = {
			"group directlist",
			"group-dnl " .. file_direct_host,
			"group-upstream " .. DNS_LOCAL,
			"group-ipset " .. table.concat(sets, ",")
		}
		insert_array_after(config_lines, tmp_lines, "#--4")
		log(string.format("  - 域名白名单(whitelist)：%s", DNS_LOCAL or "默认"))
	end
end

--代理（黑名单）列表（若子域名比 directlist 中的父后缀更具体，自动提升优先级至 #--5）
if USE_PROXY_LIST == "1" then
	local file_proxy_host = compile_user_domain_list("proxy_host", true)
	if is_file_nonzero(file_proxy_host) then
		local sets = {
			setflag .. "kwl_black",
			setflag .. "kwl_black6"
		}
		tmp_lines = {
			"group proxylist",
			"group-dnl " .. file_proxy_host,
			"group-upstream " .. DNS_TRUST,
			"group-ipset " .. table.concat(sets, ",")
		}
		if NO_IPV6_TRUST == "1" then table.insert(tmp_lines, "no-ipv6 tag:proxylist") end
		insert_array_after(config_lines, tmp_lines, "#--3")
		log(string.format("  - 代理域名表(blacklist)：%s", DNS_TRUST or "默认"))

		if compiled_direct_set then
			local specific_sub_domains = {}
			local fp = io.open(file_proxy_host, "r")
			if fp then
				for pline in fp:lines() do
					local pl = api.trim(pline or ""):lower()
					if pl ~= "" and not compiled_direct_set[pl] then
						local dot = pl:find(".", 1, true)
						while dot do
							local parent = pl:sub(dot + 1)
							if parent ~= "" and compiled_direct_set[parent] then
								specific_sub_domains[#specific_sub_domains + 1] = pl
								break
							end
							dot = pl:find(".", dot + 1, true)
						end
					end
				end
				fp:close()
			end
			local file_proxy_sub = CACHE_RULES_PATH .. "/proxy_host_specific"
			if #specific_sub_domains > 0 then
				fs.writefile(file_proxy_sub, table.concat(specific_sub_domains, "\n") .. "\n")
				local sub_lines = {
					"group proxylist_sub",
					"group-dnl " .. file_proxy_sub,
					"group-upstream " .. DNS_TRUST,
					"group-ipset " .. table.concat(sets, ",")
				}
				if NO_IPV6_TRUST == "1" then table.insert(sub_lines, "no-ipv6 tag:proxylist_sub") end
				insert_array_after(config_lines, sub_lines, "#--5")
			else
				api.remove(file_proxy_sub)
			end
		end
	end
end

--内置组(chn/gfw)优先级在自定义组后
--GFW列表：仅代理 GFW 列表模式下写入 kwl_gfw 集合；绕过中国大陆模式下仅用于防泄漏/防劫持 DNS 分流而不写 kwl_gfw，避免共享 CDN 污染国内直连网段
if GFWLIST == "1" and is_file_nonzero(RULES_PATH .. "/gfwlist") then
	local sets = {
		setflag .. "kwl_gfw",
		setflag .. "kwl_gfw6"
	}
	tmp_lines = {
		"gfwlist-file " .. RULES_PATH .. "/gfwlist",
		"add-taggfw-ip " .. table.concat(sets, ",")
	}
	if NO_IPV6_TRUST == "1" then table.insert(tmp_lines, "no-ipv6 tag:gfw") end
	merge_array(config_lines, tmp_lines)
	log(string.format("  - 防火墙域名表(gfwlist)：%s", DNS_TRUST or "默认"))
elseif not IS_RETURNHOME and CHNLIST == "direct" and DEFAULT_MODE == "proxy" and is_file_nonzero(RULES_PATH .. "/gfwlist") then
	tmp_lines = {
		"gfwlist-file " .. RULES_PATH .. "/gfwlist"
	}
	if NO_IPV6_TRUST == "1" then table.insert(tmp_lines, "no-ipv6 tag:gfw") end
	merge_array(config_lines, tmp_lines)
	log(string.format("  - 海外受阻域名防泄漏解析(gfwlist 仅 DNS 分流)：%s", DNS_TRUST or "默认"))
end

--中国列表
if CHNLIST ~= "0" and is_file_nonzero(RULES_PATH .. "/chnlist") then
	if CHNLIST == "direct" then
		local sets = {
			setflag .. "kwl_chn",
			setflag .. "kwl_chn6"
		}
		tmp_lines = {
			"chnlist-file " .. RULES_PATH .. "/chnlist",
			"ipset-name4 " .. setflag .. "kwl_chn_static",
			"ipset-name6 " .. setflag .. "kwl_chn6_static",
			"add-tagchn-ip " .. table.concat(sets, ",")
		}
		merge_array(config_lines, tmp_lines)
		log(string.format("  - 中国域名表(chnlist)：%s", DNS_LOCAL or "默认"))
	end

	--回中国模式
	if CHNLIST == "proxy" then
		local sets = {
			setflag .. "kwl_chn",
			setflag .. "kwl_chn6"
		}
		tmp_lines = {
			"group chn_proxy",
			"group-dnl " .. RULES_PATH .. "/chnlist",
			"group-upstream " .. DNS_TRUST,
			"group-ipset " .. table.concat(sets, ",")
		}
		if NO_IPV6_TRUST == "1" then table.insert(tmp_lines, "no-ipv6 tag:chn_proxy") end
		insert_array_after(config_lines, tmp_lines, "#--1")
		log(string.format("  - 中国域名表(chnlist)：%s", DNS_TRUST or "默认"))
	end
end

--分流规则（简洁分流混合兼容模式：支持 geosite 单遍展开，严格按自顶向下规则顺序首条命中去重，并区分黑洞屏蔽/直连/代理解析组）
if IS_SHUNT_NODE and not only_global then
	local claimed_domain = {}
	local direct_domain = {}
	local proxy_domain = {}
	local black_domain = {}
	local all_gs, all_gs_seen = {}, {}
	local ordered_rule_items = {}
	local CACHE_FLAG_PATH = CACHE_RULES_PATH .. "/" .. FLAG
	local shunt_direct_host = CACHE_FLAG_PATH .. "/shunt_direct_host"
	local shunt_direct_host_tmp = shunt_direct_host .. "_tmp"
	local shunt_proxy_host = CACHE_FLAG_PATH .. "/shunt_proxy_host"
	local shunt_black_host = CACHE_FLAG_PATH .. "/shunt_black_host"
	local SHUNT_LIST = file_sig(get_geosite_dat_path()) .. "|" .. tostring(CHNLIST or "") .. "|"
		.. ((CHNLIST == "direct") and file_sig(RULES_PATH .. "/chnlist") or "") .. "|"

	local t = api.uci_get_c(NODE)
	local simple_util = require("luci.kwall.util_simple_shunt")
	local default_node_id = simple_util.get_effective_default_node(t)
	simple_util.foreach_shunt_compat(t, function(s)
		local _node_id = t[s[".name"]]
		if _node_id then
			if _node_id == "_default" then
				_node_id = default_node_id
			end
			local dest_tbl = proxy_domain
			if _node_id == "_direct" then
				dest_tbl = direct_domain
			elseif _node_id == "_blackhole" then
				dest_tbl = black_domain
			end

			local domain_list = s.domain_list or ""
			for line in string.gmatch(domain_list, "[^\r\n]+") do
				line = api.trim(line)
				if line ~= "" and not line:find("^#") and not line:find("^regexp:") and not line:find("^ext:") and not line:find("^rule%-set:") and not line:find("^rs:") then
					local gs = line:match("^geosite[/:](.+)$")
					if gs then
						gs = api.trim(gs)
						if gs ~= "" then
							local gs_low = gs:lower()
							if not all_gs_seen[gs_low] then
								all_gs_seen[gs_low] = true
								all_gs[#all_gs + 1] = gs
							end
							ordered_rule_items[#ordered_rule_items + 1] = { kind = "gs", val = gs_low, raw = gs, dest = dest_tbl }
						end
					else
						if line:find("^domain:") or line:find("^full:") then
							line = string.match(line, ":([^:]+)$") or ""
						end
						line = api.get_std_domain(line)
						if line ~= "" and not line:find("#") and not line:find(":") then
							ordered_rule_items[#ordered_rule_items + 1] = { kind = "dom", val = line, dest = dest_tbl }
						end
					end
				end
			end

			SHUNT_LIST = SHUNT_LIST .. domain_list .. "|" .. tostring(_node_id) .. "\n"

			if _node_id == "_direct" then
				log(string.format("  - 简洁分流直连规则(%s)：%s", s.remarks, DNS_LOCAL or "直连"))
			elseif _node_id == "_blackhole" then
				log(string.format("  - 简洁分流屏蔽规则(%s)：DNS 阻断", s.remarks))
			else
				log(string.format("  - 简洁分流代理规则(%s)：%s", s.remarks, DNS_TRUST or "默认"))
			end
		end
	end)

	local MD5_FILE = CACHE_FLAG_PATH .. "/md5.txt"
	local cache_md5 = ""
	if fs.access(MD5_FILE) then
		cache_md5 = fs.readfile(MD5_FILE)
	end
	local new_md5 = api.md5_string(SHUNT_LIST)
	local need_rebuild = (cache_md5 == "" or new_md5 == "" or cache_md5 ~= new_md5)
	if need_rebuild then
		api.remove(CACHE_FLAG_PATH)
		fs.mkdirr(CACHE_FLAG_PATH)
		local gs_expanded = {}
		if #all_gs > 0 then
			expand_geosite_tags(all_gs, nil, nil, gs_expanded)
		end
		for _, item in ipairs(ordered_rule_items) do
			if item.kind == "dom" then
				insert_unique(item.dest, item.val, claimed_domain)
			elseif item.kind == "gs" then
				local bucket = gs_expanded[item.val]
				local glist = bucket and bucket.list or nil
				if glist then
					for i = 1, #glist do
						insert_unique(item.dest, glist[i], claimed_domain)
					end
				end
			end
		end
		fs.writefile(MD5_FILE, new_md5)
	end

	if need_rebuild and not is_file_nonzero(shunt_direct_host_tmp) then
		if #direct_domain > 0 then
			local f_out = io.open(shunt_direct_host_tmp, "w")
			if f_out then
				for i = 1, #direct_domain do
					f_out:write(direct_domain[i] .. "\n")
				end
				f_out:close()
			end
		end
	end

	if need_rebuild and not is_file_nonzero(shunt_proxy_host) then
		if #proxy_domain > 0 then
			local f_out = io.open(shunt_proxy_host, "w")
			if f_out then
				for i = 1, #proxy_domain do
					f_out:write(proxy_domain[i] .. "\n")
				end
				f_out:close()
			end
		end
	end

	if need_rebuild and not is_file_nonzero(shunt_black_host) then
		if #black_domain > 0 then
			local f_out = io.open(shunt_black_host, "w")
			if f_out then
				for i = 1, #black_domain do
					f_out:write(black_domain[i] .. "\n")
				end
				f_out:close()
			end
		end
	end

	-- 与 chnlist 比对（直连模式下避免重复加载已在 chnlist 中的国内域名）
	if is_file_nonzero(shunt_direct_host_tmp) and CHNLIST == "direct" and is_file_nonzero(RULES_PATH .. "/chnlist") then
		local chn_domain_set = {}
		local f_chn = io.open(RULES_PATH .. "/chnlist", "r")
		if f_chn then
			for line in f_chn:lines() do
				if line ~= "" then
					chn_domain_set[line] = true
				end
			end
			f_chn:close()
		end
		local f_in = io.open(shunt_direct_host_tmp, "r")
		local f_out = io.open(shunt_direct_host, "w")
		if f_in and f_out then
			for line in f_in:lines() do
				line = string.lower(line)
				local valid_domain = line ~= "" and line:find("%.") and line:sub(1, 1) ~= "."
				if valid_domain and not chn_domain_set[line] then
					f_out:write(line .. "\n")
				end
			end
		end
		if f_in then f_in:close() end
		if f_out then f_out:close() end
		api.remove(shunt_direct_host_tmp)
	elseif is_file_nonzero(shunt_direct_host_tmp) then
		os.rename(shunt_direct_host_tmp, shunt_direct_host)
	end

	if is_file_nonzero(shunt_black_host) then
		block_dnl_files[#block_dnl_files + 1] = shunt_black_host
	end

	if is_file_nonzero(shunt_direct_host) then
		if not compiled_direct_set then compiled_direct_set = {} end
		local fsd = io.open(shunt_direct_host, "r")
		if fsd then
			for dline in fsd:lines() do
				local dl = api.trim(dline or ""):lower()
				if dl ~= "" then compiled_direct_set[dl] = true end
			end
			fsd:close()
		end
		local direct_sets = {
			setflag .. "kwl_white",
			setflag .. "kwl_white6"
		}
		tmp_lines = {
			"group shunt_direct",
			"group-dnl " .. shunt_direct_host,
			"group-upstream " .. DNS_LOCAL,
			"group-ipset " .. table.concat(direct_sets, ",")
		}
		insert_array_after(config_lines, tmp_lines, "#--4")
	end

	if is_file_nonzero(shunt_proxy_host) then
		local sets = {
			setflag .. "kwl_shunt",
			setflag .. "kwl_shunt6"
		}
		tmp_lines = {
			"group shuntlist",
			"group-dnl " .. shunt_proxy_host,
			"group-upstream " .. DNS_TRUST,
			"group-ipset " .. table.concat(sets, ",")
		}
		if NO_IPV6_TRUST == "1" then table.insert(tmp_lines, "no-ipv6 tag:shuntlist") end
		insert_array_after(config_lines, tmp_lines, "#--2")

		if compiled_direct_set then
			local shunt_sub_domains = {}
			local fsp = io.open(shunt_proxy_host, "r")
			if fsp then
				for pline in fsp:lines() do
					local pl = api.trim(pline or ""):lower()
					if pl ~= "" and not compiled_direct_set[pl] then
						local dot = pl:find(".", 1, true)
						while dot do
							local parent = pl:sub(dot + 1)
							if parent ~= "" and compiled_direct_set[parent] then
								shunt_sub_domains[#shunt_sub_domains + 1] = pl
								break
							end
							dot = pl:find(".", dot + 1, true)
						end
					end
				end
				fsp:close()
			end
			local file_shunt_sub = CACHE_FLAG_PATH .. "/shunt_proxy_specific"
			if #shunt_sub_domains > 0 then
				fs.writefile(file_shunt_sub, table.concat(shunt_sub_domains, "\n") .. "\n")
				local sub_lines = {
					"group shuntlist_sub",
					"group-dnl " .. file_shunt_sub,
					"group-upstream " .. DNS_TRUST,
					"group-ipset " .. table.concat(sets, ",")
				}
				if NO_IPV6_TRUST == "1" then table.insert(sub_lines, "no-ipv6 tag:shuntlist_sub") end
				insert_array_after(config_lines, sub_lines, "#--5")
			else
				api.remove(file_shunt_sub)
			end
		end
	end
end

if #block_dnl_files > 0 then
	tmp_lines = {
		"group null",
		"group-dnl " .. table.concat(block_dnl_files, ",")
	}
	insert_array_after(config_lines, tmp_lines, "#--6")
end

--只使用gfwlist模式，GFW列表以外的域名及默认使用直连DNS
if GFWLIST == "1" and CHNLIST == "0" then DEFAULT_TAG = "chn" end

--回中国模式，中国列表以外的域名默认使用海外本地直连DNS
if CHNLIST == "proxy" then DEFAULT_TAG = "chn" end

--全局模式，默认使用远程DNS
if only_global then
	DEFAULT_TAG = "gfw"
	if NO_IPV6_TRUST == "1" and not IS_SHUNT_NODE then
		table.insert(config_lines, "no-ipv6")
	end
end

--是否接受直连 DNS 空响应
if DEFAULT_TAG == "none_noip" then table.insert(config_lines, "noip-as-chnip") end

if not DEFAULT_TAG or DEFAULT_TAG == "smart" or DEFAULT_TAG == "none_noip" then DEFAULT_TAG = "none" end

table.insert(config_lines, "default-tag " .. DEFAULT_TAG)

if DEFAULT_TAG == "none" then
	table.insert(config_lines, "verdict-cache 5000")
end

table.insert(config_lines, "hosts")

if DEFAULT_TAG == "chn" then
	log(string.format("  - 默认 DNS ：%s", DNS_LOCAL))
elseif DEFAULT_TAG == "gfw" then
	log(string.format("  - 默认 DNS ：%s", DNS_TRUST))
else
	log(string.format("  - 默认 DNS ：%s", "智能匹配"))
end

local function build_procd_dnl_watch_sig(lines)
	local parts, seen = {}, {}
	local stock_chn = RULES_PATH .. "/chnlist"
	local stock_gfw = RULES_PATH .. "/gfwlist"
	local function add_path(raw_p)
		local p = api.trim(raw_p or "")
		if p == "" or seen[p] then return end
		seen[p] = true
		if p == stock_chn or p == stock_gfw then
			parts[#parts + 1] = p .. "=" .. file_sig(p)
		else
			local body = fs.readfile(p) or ""
			local dg = (api.md5_string and api.md5_string(body)) or (tostring(#body) .. ":" .. file_sig(p))
			parts[#parts + 1] = p .. "=" .. dg
		end
	end
	for i = 1, #lines do
		local ln = lines[i] or ""
		local csv = ln:match("^group%-dnl%s+(.+)$")
		if csv then
			for p in csv:gmatch("[^,]+") do add_path(p) end
		else
			local sf = ln:match("^gfwlist%-file%s+(.+)$") or ln:match("^chnlist%-file%s+(.+)$")
			if sf then add_path(sf) end
		end
	end
	table.sort(parts)
	local blob = table.concat(parts, "\n")
	return (api.md5_string and api.md5_string(blob)) or blob
end

--输出配置文件（首行嵌入外部域名表摘要签名，确保 procd file watch 100% 感知外部列表内容变更）
if #config_lines > 0 then
	print("# kwl-dnl-sig: " .. build_procd_dnl_watch_sig(config_lines))
	for i = 1, #config_lines do
		local line = config_lines[i]
		if line ~= "" and not line:find("^#--") then
			print(line)
		end
	end
end

log("  - ChinaDNS-NG已作为Dnsmasq上游，如果你自行配置了错误的DNS流程，将会导致域名(直连/代理)分流失效！！！")
