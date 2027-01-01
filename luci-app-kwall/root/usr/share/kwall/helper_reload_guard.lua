-- Copyright (C) 2026 kiddin9
-- Single-pass Reload Zero-Leak Shield set harvester, 32/128-bit disjoint CIDR coalescer & UID/GID resolver
-- Replaces ~128 shell/nft/awk/grep/lua subprocess forks on reload with 1 single batch Lua pass.

local wdir = arg[1]
if not wdir or wdir == "" then os.exit(1) end

local guard_mode = os.getenv("KWL_RG_MODE") or "bypass_cn"
local guard_v6 = (os.getenv("KWL_RG_V6") == "1")
local lan_mode = os.getenv("KWL_RG_LAN_MODE") or "default"
local g_local = (os.getenv("KWL_RG_LOCAL") == "1")
local eff_svcs = os.getenv("KWL_RG_SVCS") or ""
local rules_path = os.getenv("KWL_RG_RULES") or "/usr/share/kwall/rules"

local function trim(s)
	return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

-- 1. Parse single `nft -nn list table` dump into sets_map[set_name] = { tok1, tok2, ... }
local sets_map = {}
local tf = io.open(wdir .. "/live_table.nft", "r")
if tf then
	local dump = tf:read("*a") or ""
	tf:close()
	for sname, sbody in dump:gmatch("set%s+([%w_%-]+)%s*(%b{})") do
		local el_blk = sbody:match("elements%s*=%s*(%b{})")
		if el_blk then
			local inner = el_blk:sub(2, -2)
			local arr, seen = {}, {}
			for part in inner:gmatch("[^,]+") do
				local p = trim(part)
				if p ~= "" then
					local a, sep, b = p:match("^(%S+)%s*(%-?)%s*(%S*)$")
					local cand = ""
					if a then
						if sep == "-" and b ~= "" then
							cand = a .. "-" .. b
						else
							cand = a
						end
					end
					if cand ~= "" and not seen[cand] then
						seen[cand] = true
						arr[#arr + 1] = cand
					end
				end
			end
			sets_map[sname] = arr
		end
	end
end

local function read_lines_file(path, out)
	local f = io.open(path, "r")
	if not f then return false end
	local had = false
	for ln in f:lines() do
		local s = trim(ln:gsub("#.*$", ""))
		if s ~= "" then
			out[#out + 1] = s
			had = true
		end
	end
	f:close()
	return had
end

local function append_set(out, sname)
	local arr = sets_map[sname]
	if arr then
		for i = 1, #arr do out[#out + 1] = arr[i] end
		return #arr > 0
	end
	return false
end

-- 2. Disjoint IPv4 32-bit interval coalescer -> CIDR list
local pow2_32 = { [0] = 1 }
for i = 1, 32 do pow2_32[i] = pow2_32[i - 1] * 2 end

local function ip4_to_u32(s)
	local a, b, c, d = s:match("^(%d+)%.(%d+)%.(%d+)%.(%d+)$")
	if not a then return nil end
	a, b, c, d = tonumber(a), tonumber(b), tonumber(c), tonumber(d)
	if a > 255 or b > 255 or c > 255 or d > 255 then return nil end
	return ((a * 256 + b) * 256 + c) * 256 + d
end

local function u32_to_ip4(u)
	local d = u % 256; u = (u - d) / 256
	local c = u % 256; u = (u - c) / 256
	local b = u % 256; local a = (u - b) / 256
	return string.format("%d.%d.%d.%d", a, b, c, d)
end

local function merge_v4(items)
	if #items == 0 then return {} end
	local ivs = {}
	for i = 1, #items do
		local s = trim(items[i]:gsub("#.*$", ""))
		if s ~= "" then
			local dash = s:find("-", 1, true)
			if dash then
				local u1 = ip4_to_u32(s:sub(1, dash - 1))
				local u2 = ip4_to_u32(s:sub(dash + 1))
				if u1 and u2 and u2 >= u1 then ivs[#ivs + 1] = { u1, u2 } end
			else
				local sl = s:find("/", 1, true)
				local ip_s, plen = s, 32
				if sl then
					ip_s = s:sub(1, sl - 1)
					plen = tonumber(s:sub(sl + 1))
				end
				local u = ip4_to_u32(ip_s)
				if u and plen and plen >= 0 and plen <= 32 and math.floor(plen) == plen then
					if plen == 0 then
						ivs[#ivs + 1] = { 0, 4294967295 }
					else
						local sz = pow2_32[32 - plen]
						local st = math.floor(u / sz) * sz
						ivs[#ivs + 1] = { st, st + sz - 1 }
					end
				end
			end
		end
	end
	if #ivs == 0 then return {} end
	table.sort(ivs, function(a, b)
		if a[1] ~= b[1] then return a[1] < b[1] end
		return a[2] < b[2]
	end)
	local merged = { { ivs[1][1], ivs[1][2] } }
	for i = 2, #ivs do
		local top = merged[#merged]
		local cur = ivs[i]
		if cur[1] <= top[2] + 1 then
			if cur[2] > top[2] then top[2] = cur[2] end
		else
			merged[#merged + 1] = { cur[1], cur[2] }
		end
	end
	local out = {}
	for i = 1, #merged do
		local cur, hi = merged[i][1], merged[i][2]
		while cur <= hi do
			local rem = hi - cur + 1
			local step = 1
			local p = 32
			while p > 0 do
				local nxt = step * 2
				if nxt > rem or (cur % nxt) ~= 0 then break end
				step = nxt
				p = p - 1
			end
			out[#out + 1] = (p == 32) and u32_to_ip4(cur) or (u32_to_ip4(cur) .. "/" .. p)
			cur = cur + step
		end
	end
	return out
end

-- 3. Disjoint IPv6 128-bit interval coalescer -> CIDR list (8x 16-bit big-endian limbs)
local function parse_v6_addr(s)
	s = s:gsub("^%[", ""):gsub("%]$", "")
	if s == "" or s:find("[^0-9a-fA-F:%.]") then return nil end
	local v4_tail = s:match(":(%d+%.%d+%.%d+%.%d+)$")
	if v4_tail then
		local u = ip4_to_u32(v4_tail)
		if not u then return nil end
		local hi16 = math.floor(u / 65536)
		local lo16 = u % 65536
		s = s:sub(1, #s - #v4_tail) .. string.format("%x:%x", hi16, lo16)
	end
	local dcol = s:find("::", 1, true)
	local left_parts, right_parts = {}, {}
	if dcol then
		local lstr = s:sub(1, dcol - 1)
		local rstr = s:sub(dcol + 2)
		if rstr:find("::", 1, true) then return nil end
		if lstr ~= "" then
			for seg in lstr:gmatch("[^:]+") do left_parts[#left_parts + 1] = seg end
		end
		if rstr ~= "" then
			for seg in rstr:gmatch("[^:]+") do right_parts[#right_parts + 1] = seg end
		end
		if #left_parts + #right_parts > 8 then return nil end
	else
		for seg in s:gmatch("[^:]+") do left_parts[#left_parts + 1] = seg end
		if #left_parts ~= 8 then return nil end
	end
	local w = {}
	for i = 1, #left_parts do
		if #left_parts[i] > 4 then return nil end
		local v = tonumber(left_parts[i], 16)
		if not v then return nil end
		w[#w + 1] = v
	end
	if dcol then
		for _ = 1, 8 - (#left_parts + #right_parts) do w[#w + 1] = 0 end
		for i = 1, #right_parts do
			if #right_parts[i] > 4 then return nil end
			local v = tonumber(right_parts[i], 16)
			if not v then return nil end
			w[#w + 1] = v
		end
	end
	if #w ~= 8 then return nil end
	return w
end

local function cmp128(a, b)
	for i = 1, 8 do
		if a[i] ~= b[i] then return (a[i] < b[i]) and -1 or 1 end
	end
	return 0
end

local function clone128(a)
	return { a[1], a[2], a[3], a[4], a[5], a[6], a[7], a[8] }
end

local function add1_128(a)
	local r = clone128(a)
	for i = 8, 1, -1 do
		if r[i] < 65535 then
			r[i] = r[i] + 1
			return r, false
		end
		r[i] = 0
	end
	return r, true
end

local function mask_range_128(w, plen)
	local lo, hi = {}, {}
	for i = 1, 8 do
		local bit_pos = (i - 1) * 16
		if plen >= bit_pos + 16 then
			lo[i], hi[i] = w[i], w[i]
		elseif plen <= bit_pos then
			lo[i], hi[i] = 0, 65535
		else
			local keep = plen - bit_pos
			local blk = 2 ^ (16 - keep)
			local base = math.floor(w[i] / blk) * blk
			lo[i] = base
			hi[i] = base + blk - 1
		end
	end
	return lo, hi
end

local function trailing_zeros_128(w)
	local tz = 0
	for i = 8, 1, -1 do
		local v = w[i]
		if v == 0 then
			tz = tz + 16
		else
			while (v % 2) == 0 do
				tz = tz + 1
				v = v / 2
			end
			break
		end
	end
	return tz
end

local function fmt_v6(w)
	return string.format("%x:%x:%x:%x:%x:%x:%x:%x", w[1], w[2], w[3], w[4], w[5], w[6], w[7], w[8])
end

local function merge_v6(items)
	if #items == 0 then return {} end
	local ivs = {}
	for i = 1, #items do
		local s = trim(items[i]:gsub("#.*$", ""))
		if s ~= "" then
			local dash = s:find("-", 1, true)
			if dash then
				local a = parse_v6_addr(s:sub(1, dash - 1))
				local b = parse_v6_addr(s:sub(dash + 1))
				if a and b and cmp128(a, b) <= 0 then ivs[#ivs + 1] = { a, b } end
			else
				local sl = s:find("/", 1, true)
				local ip_s, plen = s, 128
				if sl then
					ip_s = s:sub(1, sl - 1)
					plen = tonumber(s:sub(sl + 1))
				end
				local w = parse_v6_addr(ip_s)
				if w and plen and plen >= 0 and plen <= 128 and math.floor(plen) == plen then
					local lo, hi = mask_range_128(w, plen)
					ivs[#ivs + 1] = { lo, hi }
				end
			end
		end
	end
	if #ivs == 0 then return {} end
	table.sort(ivs, function(a, b)
		local c = cmp128(a[1], b[1])
		if c ~= 0 then return c < 0 end
		return cmp128(a[2], b[2]) < 0
	end)
	local merged = { { ivs[1][1], ivs[1][2] } }
	for i = 2, #ivs do
		local top = merged[#merged]
		local cur = ivs[i]
		local top_plus1, ovf = add1_128(top[2])
		if ovf or cmp128(cur[1], top_plus1) <= 0 then
			if cmp128(cur[2], top[2]) > 0 then top[2] = cur[2] end
		else
			merged[#merged + 1] = { cur[1], cur[2] }
		end
	end
	local out = {}
	for i = 1, #merged do
		local cur, target_hi = merged[i][1], merged[i][2]
		while true do
			local min_plen = 128 - trailing_zeros_128(cur)
			local chosen_p, chosen_hi = 128, cur
			for p = min_plen, 128 do
				local _, cand_hi = mask_range_128(cur, p)
				if cmp128(cand_hi, target_hi) <= 0 then
					chosen_p, chosen_hi = p, cand_hi
					break
				end
			end
			out[#out + 1] = (chosen_p == 128) and fmt_v6(cur) or (fmt_v6(cur) .. "/" .. chosen_p)
			if cmp128(chosen_hi, target_hi) >= 0 then break end
			local nxt, ovf = add1_128(chosen_hi)
			if ovf then break end
			cur = nxt
		end
	end
	return out
end

local function filter_mac(items)
	local out, seen = {}, {}
	for i = 1, #items do
		local m = items[i]:lower()
		if m:match("^%x%x:%x%x:%x%x:%x%x:%x%x:%x%x$") and not seen[m] then
			seen[m] = true
			out[#out + 1] = m
		end
	end
	return out
end

local function write_elem_file(name, elems)
	if not elems or #elems == 0 then return end
	local f = io.open(wdir .. "/" .. name .. ".txt", "w")
	if not f then return end
	f:write(table.concat(elems, "\n"), "\n")
	f:close()
end

-- Build sets
local direct4 = {}
read_lines_file(wdir .. "/extra_direct4.in", direct4)
for _, s in ipairs({ "kwall_lanlist", "kwall_locallist", "kwall_wanlist", "kwall_vpslist", "kwl_isp_dns", "kwall_whitelist_s", "kwall_whitelist" }) do
	append_set(direct4, s)
end
write_elem_file("direct4", merge_v4(direct4))

local lan_p4 = {}
append_set(lan_p4, "kwall_lan_proxy")
write_elem_file("lan_proxy4", merge_v4(lan_p4))

local direct6 = {}
read_lines_file(wdir .. "/extra_direct6.in", direct6)
for _, s in ipairs({ "kwall_lanlist6", "kwall_locallist6", "kwall_wanlist6", "kwall_vpslist6", "kwl_isp_dns6", "kwall_whitelist6_s", "kwall_whitelist6" }) do
	append_set(direct6, s)
end
write_elem_file("direct6", merge_v6(direct6))

local lan_p6 = {}
append_set(lan_p6, "kwall_lan_proxy6")
write_elem_file("lan_proxy6", merge_v6(lan_p6))

if guard_mode == "bypass_cn" or guard_mode == "rh_cn_only" then
	local chn4 = {}
	if not append_set(chn4, "kwall_chnroute_s") then
		read_lines_file(rules_path .. "/chnroute", chn4)
	end
	append_set(chn4, "kwall_chnroute")
	write_elem_file("chn4", merge_v4(chn4))

	if guard_v6 or guard_mode == "rh_cn_only" then
		local chn6 = {}
		if not append_set(chn6, "kwall_chnroute6_s") then
			read_lines_file(rules_path .. "/chnroute6", chn6)
		end
		append_set(chn6, "kwall_chnroute6")
		write_elem_file("chn6", merge_v6(chn6))
	end
end

if guard_mode == "gfw_only" or guard_mode == "rh_cn_only" or guard_mode == "bypass_cn" then
	local proxy4 = {}
	if guard_mode == "gfw_only" then append_set(proxy4, "kwall_gfwlist") end
	for _, s in ipairs({ "kwall_blacklist_s", "kwall_blacklist", "kwall_shuntlist_s", "kwall_shuntlist" }) do
		append_set(proxy4, s)
	end
	read_lines_file(wdir .. "/extra_proxy4.in", proxy4)
	write_elem_file("proxy4", merge_v4(proxy4))

	if guard_v6 then
		local proxy6 = {}
		if guard_mode == "gfw_only" then append_set(proxy6, "kwall_gfwlist6") end
		for _, s in ipairs({ "kwall_blacklist6_s", "kwall_blacklist6", "kwall_shuntlist6_s", "kwall_shuntlist6" }) do
			append_set(proxy6, s)
		end
		write_elem_file("proxy6", merge_v6(proxy6))
	end
end

local b_mac, b_ip4, b_ip6 = {}, {}, {}
append_set(b_mac, "kwl_bypass_mac")
append_set(b_ip4, "kwl_bypass_ip")
append_set(b_ip6, "kwl_bypass_ip6")
write_elem_file("b_mac", filter_mac(b_mac))
write_elem_file("b_ip4", merge_v4(b_ip4))
write_elem_file("b_ip6", merge_v6(b_ip6))

if lan_mode == "whitelist" then
	local w_mac, w_ip4, w_ip6 = {}, {}, {}
	append_set(w_mac, "kwl_wl_mac")
	append_set(w_ip4, "kwl_wl_ip")
	append_set(w_ip6, "kwl_wl_ip6")
	write_elem_file("w_mac", filter_mac(w_mac))
	write_elem_file("w_ip4", merge_v4(w_ip4))
	write_elem_file("w_ip6", merge_v6(w_ip6))
end

-- 4. Single-pass /etc/passwd and /etc/group UID/GID resolution (0 grep forks)
local uids_out, gids_out = {}, {}
if g_local then
	local cand_u = { "dnsmasq", "ntp", "ubus", "logd" }
	local cand_g = { "dnsmasq", "ntp", "ubus", "logd" }
	local allowed = {
		aria2 = true, transmission = true, qbittorrent = true, adguardhome = true,
		mosdns = true, smartdns = true, alist = true, openlist = true,
		syncthing = true, frpc = true, cloudflared = true,
	}
	for svc in eff_svcs:gmatch("%S+") do
		if allowed[svc] then
			cand_u[#cand_u + 1] = svc
			cand_g[#cand_g + 1] = svc
		elseif svc == "dockerd" then
			cand_g[#cand_g + 1] = "docker"
		end
	end
	local pw_set, gr_set = {}, {}
	local pf = io.open("/etc/passwd", "r")
	if pf then
		for ln in pf:lines() do
			local name = ln:match("^([^:]+):")
			if name then pw_set[name] = true end
		end
		pf:close()
	end
	local gf = io.open("/etc/group", "r")
	if gf then
		for ln in gf:lines() do
			local name = ln:match("^([^:]+):")
			if name then gr_set[name] = true end
		end
		gf:close()
	end
	local seen_u, seen_g = {}, {}
	for _, u in ipairs(cand_u) do
		if pw_set[u] and not seen_u[u] then
			seen_u[u] = true
			uids_out[#uids_out + 1] = '"' .. u .. '"'
		end
	end
	for _, g in ipairs(cand_g) do
		if gr_set[g] and not seen_g[g] then
			seen_g[g] = true
			gids_out[#gids_out + 1] = '"' .. g .. '"'
		end
	end
end
local idf = io.open(wdir .. "/ugids.env", "w")
if idf then
	idf:write("valid_uids='" .. table.concat(uids_out, ", ") .. "'\n")
	idf:write("valid_gids='" .. table.concat(gids_out, ", ") .. "'\n")
	idf:close()
end
