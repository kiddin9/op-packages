-- Copyright (C) 2026 kiddin9
-- Lazy-loaded KWall API extension module (transparently mounted into luci.kwall.api)
local _M = require "luci.kwall.api"
local com = _M._com
local is_placeholder_node_addr = _M._is_placeholder_node_addr
setfenv(1, _M)
local function hot_clash_req(...) if not _M._hot_clash_req then require("luci.kwall.api_reload") end return _M._hot_clash_req(...) end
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

	-- Allocate distinct local ephemeral ports via zero-fork nixio bind probe
	local base_port = 49100 + ((tonumber(nixio.getpid and nixio.getpid()) or 0) % 600) * 2
	local used_ports = {}
	for _, item in ipairs(prepared) do
		local p = alloc_ephemeral_tcp_port(base_port, used_ports)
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
local _SPEEDTEST_PROVIDERS = {
	{ key = "cloudflare", label = "Cloudflare", url = "https://speed.cloudflare.com/__down?bytes=4000000", probe = "https://cp.cloudflare.com/generate_204" },
	{ key = "apple", label = "Apple CDN", url = "https://mensura.cdn-apple.com/api/v1/gm/slurp?size=4000000", probe = "https://www.gstatic.com/generate_204" },
	{ key = "cachefly", label = "CacheFly", url = "https://cachefly.cachefly.net/5mb.test", probe = "https://www.gstatic.com/generate_204" },
}

function run_single_node_speed_microtest(nid, pref_provider)
	nid = trim(tostring(nid or ""))
	pref_provider = trim(tostring(pref_provider or "")):lower()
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

		-- Phase 1: 4 rapid lightweight 204 RTT samples (gstatic + cloudflare mix so CF-blocked exits still measure RTT!)
		local rtt_samples = {}
		local jf = work_dir .. "/jit.txt"
		local p1_url = (pref_provider == "apple") and "https://www.gstatic.com/generate_204" or "https://cp.cloudflare.com/generate_204"
		local jit_cmd = string.format(
			"/usr/bin/curl -ks -o /dev/null -x %s --connect-timeout 2 --max-time 2 -w '%%{http_code}:%%{time_pretransfer}:%%{time_starttransfer}\n' "
			.. "'%s?s=1' '%s?s=2' 'https://www.gstatic.com/generate_204?s=3' 'https://www.gstatic.com/generate_204?s=4' > %s 2>/dev/null",
			util.shellquote(px), p1_url, p1_url, util.shellquote(jf)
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
			pcall(record_delay_history_batch, { [nid] = { ok = true, ms = median_ms, ts = now_ts } })
		else
			pcall(record_delay_history_batch, { [nid] = { ok = false, ms = 0, ts = now_ts } })
			out_rec = {
				ok = false,
				tier = "red",
				error_code = "handshake_fail",
				error = i18n.translate("Proxy handshake unreachable; verify node connectivity first"),
				ts = now_ts,
			}
			return
		end

		-- Build ordered provider list respecting requested provider first, then resilient fallbacks
		local ordered = {}
		for _, pv in ipairs(_SPEEDTEST_PROVIDERS) do
			if pv.key == pref_provider then ordered[#ordered + 1] = pv end
		end
		for _, pv in ipairs(_SPEEDTEST_PROVIDERS) do
			if pv.key ~= pref_provider then ordered[#ordered + 1] = pv end
		end

		-- Phase 2: Bounded <=4MB / 5s throughput + concurrent Loaded-RTT (<1KB) to quantify under-load bufferbloat
		local last_http_code = 0
		local first_tried = ordered[1] and ordered[1].key or "cloudflare"
		for _, pv in ipairs(ordered) do
			local rf = work_dir .. "/spd.txt"
			local lf = work_dir .. "/ld_jit.txt"
			local cmd = string.format(
				"/usr/bin/curl -ksL -r 0-3999999 -o /dev/null -x %s --connect-timeout 3 --max-time 5 -w '%%{http_code}:%%{size_download}:%%{time_starttransfer}:%%{time_total}' %s > %s 2>/dev/null & _dp=$!; "
				.. "( sleep 0.35 2>/dev/null || sleep 1; if kill -0 $_dp 2>/dev/null; then /usr/bin/curl -ks -o /dev/null -x %s --connect-timeout 1.5 --max-time 2 -w '%%{http_code}:%%{time_pretransfer}:%%{time_starttransfer}\n' '%s?l=1' '%s?l=2' > %s 2>/dev/null; fi ) & _lp=$!; "
				.. "wait $_dp; _rc=$?; printf ':%%s' $_rc >> %s; wait $_lp 2>/dev/null || true",
				util.shellquote(px), util.shellquote(pv.url), util.shellquote(rf),
				util.shellquote(px), pv.probe, pv.probe, util.shellquote(lf),
				util.shellquote(rf)
			)
			sys.call(cmd)
			local raw = fs.access(rf) and (fs.readfile(rf) or "") or ""
			local lraw = fs.access(lf) and (fs.readfile(lf) or "") or ""
			pcall(fs.remove, rf)
			pcall(fs.remove, lf)
			local hcode, dl_sz, t_start, t_tot, crc = raw:match("^%s*(%d+):([%d%.]+):([%d%.]+):([%d%.]+):?(%d*)%s*$")
			hcode, dl_sz, t_start, t_tot, crc = tonumber(hcode), tonumber(dl_sz) or 0, tonumber(t_start) or 0, tonumber(t_tot) or 0, tonumber(crc) or 0
			if hcode and hcode > 0 then last_http_code = hcode end
			if hcode and hcode >= 200 and hcode < 400 and dl_sz >= 65536 and t_tot > 0 then
				local xfer_sec = t_tot - ((t_start > 0 and t_start < t_tot) and t_start or 0)
				if xfer_sec < 0.03 then xfer_sec = math.max(0.03, t_tot) end
				local bps = dl_sz / xfer_sec
				local mbps_str, mbps_num, tier = format_speed_mbps(bps)
				local loaded_ms, bloat_delta, bloat_grade = nil, nil, nil
				local l_samples = {}
				for line in lraw:gmatch("[^\r\n]+") do
					local lc, lpre, lst = line:match("^%s*(%d+):([%d%.]+):([%d%.]+)%s*$")
					lc, lpre, lst = tonumber(lc), tonumber(lpre) or 0, tonumber(lst) or 0
					if lc and lc >= 200 and lc < 400 and lst > 0 then
						local ls = (lpre > 0 and lst > lpre) and (lst - lpre) or lst
						local lms = math.max(1, math.floor(ls * 1000 + 0.5))
						if lms <= 5000 then l_samples[#l_samples + 1] = lms end
					end
				end
				if #l_samples > 0 then
					local lsum = 0
					for _, lv in ipairs(l_samples) do lsum = lsum + lv end
					loaded_ms = math.floor((lsum / #l_samples) + 0.5)
					if median_ms and median_ms > 0 then
						bloat_delta = math.max(0, loaded_ms - median_ms)
						bloat_grade = (bloat_delta <= 50) and "steady" or ((bloat_delta <= 150) and "moderate" or "congested")
					end
				end
				out_rec = {
					ok = true,
					mbps = tonumber(string.format("%.2f", mbps_num)) or mbps_num,
					mbps_str = mbps_str,
					median_ms = median_ms,
					jitter_ms = jitter_ms,
					loaded_ms = loaded_ms,
					bloat_delta_ms = bloat_delta,
					bloat_grade = bloat_grade,
					provider = pv.key,
					provider_label = pv.label,
					fallback_used = (pv.key ~= first_tried) and true or false,
					samples = #rtt_samples,
					tier = tier,
					bytes = math.floor(dl_sz),
					ts = now_ts,
				}
				break
			end
			-- If caller explicitly pinned a single provider to test, stop after trying it so actionable retry stays deterministic
			if pref_provider == "apple" or pref_provider == "cloudflare" or pref_provider == "cachefly" then
				break
			end
		end
		if not out_rec then
			local alt_pv = (first_tried == "apple") and "cloudflare" or "apple"
			out_rec = {
				ok = false,
				tier = "amber",
				error_code = "cdn_blocked",
				alive_ms = median_ms,
				tried_provider = first_tried,
				alt_provider = alt_pv,
				http_code = (last_http_code > 0) and last_http_code or nil,
				error = string.format(i18n.translate("Node tunnel is alive (%dms), but speedtest CDN was blocked or throttled"), median_ms or 0),
				ts = now_ts,
			}
		end
	end, { chunk_size = 1 })

	if not out_rec then
		out_rec = {
			ok = false,
			tier = "red",
			error_code = "harness_fail",
			error = h_err or i18n.translate("Failed to start test harness"),
			ts = now_ts,
		}
	end
	record_speed_cache(nid, out_rec)
	return out_rec
end

-- =============================================================================
-- Passive 48h Hourly Delay & Stability Ring (/tmp RAM only, zero Flash wear)
-- =============================================================================
local function _get_delay_history_file()
	return CACHE_PATH .. "/delay_history.tsv"
end

local function _parse_delay_history_rows(now_ts)
	local f = _get_delay_history_file()
	local cur_h = math.floor((tonumber(now_ts) or os.time() or 0) / 3600)
	local min_h = cur_h - 47
	local by_node = {}
	if not fs.access(f) then
		return by_node, cur_h, min_h
	end
	for line in (fs.readfile(f) or ""):gmatch("[^\r\n]+") do
		local nid, h_s, tot_s, ok_s, spk_s, mn_s, sm_s, mx_s, lm_s, lts_s =
			line:match("^([^|]+)|(%-?%d+)|(%d+)|(%d+)|(%d+)|(%d+)|(%d+)|(%d+)|(%d+)|(%d+)$")
		if nid and nid ~= "" then
			local h = tonumber(h_s) or 0
			if h >= min_h and h <= cur_h + 1 then
				local nmap = by_node[nid]
				if not nmap then
					nmap = {}
					by_node[nid] = nmap
				end
				nmap[h] = {
					hour = h,
					total = tonumber(tot_s) or 0,
					ok = tonumber(ok_s) or 0,
					spikes = tonumber(spk_s) or 0,
					min_ms = tonumber(mn_s) or 0,
					sum_ms = tonumber(sm_s) or 0,
					max_ms = tonumber(mx_s) or 0,
					last_ms = tonumber(lm_s) or 0,
					last_ts = tonumber(lts_s) or 0,
				}
			end
		end
	end
	return by_node, cur_h, min_h
end

function record_delay_history_batch(updates)
	if type(updates) ~= "table" then return end
	local now_ts = os.time() or 0
	if now_ts < 1700000000 then return end
	fs.mkdirr(CACHE_PATH)
	local by_node, cur_h, min_h = _parse_delay_history_rows(now_ts)
	local dirty = false
	for raw_nid, u in pairs(updates) do
		local nid = trim(tostring(raw_nid or ""))
		if nid ~= "" and not nid:find("|", 1, true) and type(u) == "table" and tostring(u.stage or "http") ~= "tcp" then
			local uts = tonumber(u.ts) or now_ts
			if uts < 1700000000 then uts = now_ts end
			local uh = math.floor(uts / 3600)
			if uh >= min_h and uh <= cur_h + 1 then
				local ms_n = math.floor(tonumber(u.ms) or 0)
				local is_ok = (u.ok == true and ms_n > 0)
				local nmap = by_node[nid]
				if not nmap then
					nmap = {}
					by_node[nid] = nmap
				end
				local b = nmap[uh]
				if not b then
					nmap[uh] = {
						hour = uh,
						total = 1,
						ok = is_ok and 1 or 0,
						spikes = 0,
						min_ms = is_ok and ms_n or 0,
						sum_ms = is_ok and ms_n or 0,
						max_ms = is_ok and ms_n or 0,
						last_ms = is_ok and ms_n or 0,
						last_ts = uts,
					}
					dirty = true
				else
					local prev_ok = (b.last_ms > 0)
					local dt = math.abs(uts - (b.last_ts or 0))
					if not (dt < 15 and prev_ok == is_ok and (not is_ok or math.abs(ms_n - b.last_ms) < 25)) then
						b.total = b.total + 1
						if is_ok then
							local avg = (b.ok > 0) and (b.sum_ms / b.ok) or ms_n
							local spk_lim = math.max(220, avg * 1.8)
							if b.ok >= 1 and ms_n > spk_lim and (ms_n - avg) >= 75 then
								b.spikes = b.spikes + 1
							end
							b.ok = b.ok + 1
							if b.min_ms <= 0 or ms_n < b.min_ms then b.min_ms = ms_n end
							b.sum_ms = b.sum_ms + ms_n
							if ms_n > b.max_ms then b.max_ms = ms_n end
							b.last_ms = ms_n
						else
							b.last_ms = 0
						end
						if uts > (b.last_ts or 0) then b.last_ts = uts end
						dirty = true
					end
				end
			end
		end
	end
	if not dirty then return end

	-- Cap distinct nodes at 256 by most recent sample timestamp
	local node_order = {}
	for nid, nmap in pairs(by_node) do
		local newest = 0
		for _, b in pairs(nmap) do
			if (b.last_ts or 0) > newest then newest = b.last_ts end
		end
		node_order[#node_order + 1] = { nid = nid, ts = newest }
	end
	if #node_order > 256 then
		table.sort(node_order, function(a, b) return a.ts > b.ts end)
		local keep = {}
		for i = 1, 256 do keep[node_order[i].nid] = true end
		for nid, _ in pairs(by_node) do
			if not keep[nid] then by_node[nid] = nil end
		end
	end

	local out_lines = {}
	for nid, nmap in pairs(by_node) do
		local hours = {}
		for h, _ in pairs(nmap) do hours[#hours + 1] = h end
		table.sort(hours)
		for _, h in ipairs(hours) do
			local b = nmap[h]
			out_lines[#out_lines + 1] = string.format("%s|%d|%d|%d|%d|%d|%d|%d|%d|%d",
				nid, h, b.total, b.ok, b.spikes, b.min_ms, b.sum_ms, b.max_ms, b.last_ms, b.last_ts)
		end
	end
	local dst = _get_delay_history_file()
	local tf = dst .. ".tmp." .. tostring(nixio.getpid() or "0")
	local payload = (#out_lines > 0) and (table.concat(out_lines, "\n") .. "\n") or ""
	if fs.writefile(tf, payload) then
		os.rename(tf, dst)
	else
		pcall(remove, tf)
	end
end

local function _summarize_node_buckets(nmap)
	local tot, ok, spk, sum_ms, min_ms, max_ms, active_hours = 0, 0, 0, 0, 0, 0, 0
	if type(nmap) == "table" then
		for _, b in pairs(nmap) do
			if (b.total or 0) > 0 then
				active_hours = active_hours + 1
				tot = tot + b.total
				ok = ok + (b.ok or 0)
				spk = spk + (b.spikes or 0)
				sum_ms = sum_ms + (b.sum_ms or 0)
				if (b.min_ms or 0) > 0 and (min_ms == 0 or b.min_ms < min_ms) then min_ms = b.min_ms end
				if (b.max_ms or 0) > max_ms then max_ms = b.max_ms end
			end
		end
	end
	local avg_ms = (ok > 0) and math.floor((sum_ms / ok) + 0.5) or 0
	local swing_ms = (ok > 0 and max_ms > avg_ms) and (max_ms - avg_ms) or 0
	local avail_pct = (tot > 0) and math.floor((ok * 1000 / tot) + 0.5) / 10 or 0
	local grade = "insufficient"
	local stab_score = -1
	if tot >= 2 then
		if ok == 0 then
			stab_score = 0
			grade = "poor"
		else
			local lat_base = 100.0 / (1.0 + 0.28 * math.log(1.0 + (avg_ms / 110.0)))
			local avail_ratio = ok / tot
			local swing_pen = math.min(26.0, (swing_ms / math.max(100.0, avg_ms)) * 18.0)
			local spk_pen = math.min(18.0, (spk / math.max(1, ok)) * 28.0)
			stab_score = math.max(1, math.min(99, math.floor((lat_base * (avail_ratio ^ 1.6)) - swing_pen - spk_pen + 0.5)))
			if stab_score >= 82 and avail_pct >= 92 then grade = "excellent"
			elseif stab_score >= 68 and avail_pct >= 80 then grade = "good"
			elseif stab_score >= 48 then grade = "fair"
			else grade = "poor" end
		end
	end
	return {
		total = tot,
		ok = ok,
		spikes = spk,
		active_hours = active_hours,
		avg_ms = avg_ms,
		min_ms = min_ms,
		max_ms = max_ms,
		swing_ms = swing_ms,
		availability = avail_pct,
		availability_pct = avail_pct,
		stability_score = stab_score,
		grade = grade,
	}
end

function read_delay_history_summary_map()
	local by_node = _parse_delay_history_rows(os.time() or 0)
	local out = {}
	for nid, nmap in pairs(by_node) do
		out[nid] = _summarize_node_buckets(nmap)
	end
	return out
end
get_all_delay_history_summaries = read_delay_history_summary_map

local function _parse_iso_epoch_fast(s)
	if type(s) ~= "string" or s == "" then return 0 end
	local Y, M, D, h, m, sec, rest = s:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)[Tt ](%d%d):(%d%d):(%d%d)(.*)$")
	if not Y then return 0 end
	Y, M, D = tonumber(Y), tonumber(M), tonumber(D)
	h, m, sec = tonumber(h), tonumber(m), tonumber(sec)
	local tz_off = 0
	if rest and rest ~= "" and rest ~= "Z" and rest ~= "z" then
		local sign, tzh, tzm = rest:match("([%+%-])(%d%d):?(%d%d)$")
		if sign then
			tz_off = (tonumber(tzh) * 3600 + tonumber(tzm) * 60) * (sign == "-" and -1 or 1)
		end
	end
	local y = Y - (M <= 2 and 1 or 0)
	local era = math.floor((y >= 0 and y or (y - 399)) / 400)
	local yoe = y - era * 400
	local mp = M + (M > 2 and -3 or 9)
	local doy = math.floor((153 * mp + 2) / 5) + D - 1
	local doe = yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy
	local days = era * 146097 + doe - 719468
	return days * 86400 + h * 3600 + m * 60 + sec - tz_off
end

function get_node_delay_history_report(nid, clash_proxies_map, hours_span)
	nid = trim(tostring(nid or ""))
	if type(clash_proxies_map) == "number" and hours_span == nil then
		hours_span = clash_proxies_map
		clash_proxies_map = nil
	end
	hours_span = tonumber(hours_span) or 24
	if hours_span < 12 then hours_span = 12 elseif hours_span > 48 then hours_span = 48 end
	local now_ts = os.time() or 0
	local by_node, cur_h = _parse_delay_history_rows(now_ts)
	local nmap = by_node[nid] or {}

	-- Non-destructively merge any live Sing-Box Clash API /proxies history samples (covers _urltest / fallback members!)
	if type(clash_proxies_map) == "table" and nid ~= "" then
		local cand_tags = {
			nid,
			"kwl-fo-" .. nid,
			"kwl-live-" .. nid,
			"spl-" .. nid,
			"ut-" .. nid,
			"urltest-" .. nid,
			"fallback-" .. nid,
		}
		for k, pobj in pairs(clash_proxies_map) do
			if type(k) == "string" and (k:find("^splp%-[^%-]+%-" .. nid .. "$") or k:sub(1, #nid + 1) == (nid .. ":")) then
				cand_tags[#cand_tags + 1] = k
			end
		end
		local seen_tag = {}
		for _, tag in ipairs(cand_tags) do
			if not seen_tag[tag] then
				seen_tag[tag] = true
				local pobj = clash_proxies_map[tag]
				if type(pobj) == "table" and type(pobj.history) == "table" then
					for _, pt in ipairs(pobj.history) do
						if type(pt) == "table" then
							local pts = _parse_iso_epoch_fast(pt.time)
							if pts >= 1700000000 then
								local ph = math.floor(pts / 3600)
								if ph >= (cur_h - 47) and ph <= (cur_h + 1) then
									local dms = math.floor(tonumber(pt.delay) or 0)
									local pok = (dms > 0 and dms < 65000)
									local b = nmap[ph]
									if not b then
										nmap[ph] = {
											hour = ph,
											total = 1,
											ok = pok and 1 or 0,
											spikes = 0,
											min_ms = pok and dms or 0,
											sum_ms = pok and dms or 0,
											max_ms = pok and dms or 0,
											last_ms = pok and dms or 0,
											last_ts = pts,
										}
									elseif math.abs(pts - (b.last_ts or 0)) >= 20 then
										b.total = b.total + 1
										if pok then
											b.ok = b.ok + 1
											if b.min_ms <= 0 or dms < b.min_ms then b.min_ms = dms end
											b.sum_ms = b.sum_ms + dms
											if dms > b.max_ms then b.max_ms = dms end
											b.last_ms = dms
										end
										if pts > (b.last_ts or 0) then b.last_ts = pts end
									end
								end
							end
						end
					end
				end
			end
		end
	end

	-- Seed from latest delays_cache / smart_rtt if history ring is brand new on first click
	local has_any = false
	for _, _ in pairs(nmap) do has_any = true; break end
	if not has_any and now_ts >= 1700000000 then
		local dcache = read_delays_cache()
		local d = dcache[nid]
		if type(d) == "table" and tonumber(d.ts) and tonumber(d.ts) >= 1700000000 then
			local dh = math.floor(tonumber(d.ts) / 3600)
			if dh >= (cur_h - 47) and dh <= (cur_h + 1) then
				local dms = math.floor(tonumber(d.ms) or 0)
				local dok = (d.code == "ok" and dms > 0)
				nmap[dh] = {
					hour = dh, total = 1, ok = dok and 1 or 0, spikes = 0,
					min_ms = dok and dms or 0, sum_ms = dok and dms or 0, max_ms = dok and dms or 0,
					last_ms = dok and dms or 0, last_ts = tonumber(d.ts),
				}
			end
		end
	end

	local start_h = cur_h - hours_span + 1
	local win_nmap = {}
	local slots = {}
	for h = start_h, cur_h do
		local b = nmap[h]
		local epoch_h = h * 3600
		local lbl = os.date("%H:00", epoch_h) or tostring(h)
		if b and b.total > 0 then
			win_nmap[h] = b
			local avg = (b.ok > 0) and math.floor((b.sum_ms / b.ok) + 0.5) or 0
			slots[#slots + 1] = {
				h = h,
				hour = h,
				label = lbl,
				total = b.total,
				ok = b.ok,
				spikes = b.spikes,
				avg = avg,
				avg_ms = avg,
				min = b.min_ms,
				min_ms = b.min_ms,
				max = b.max_ms,
				max_ms = b.max_ms,
			}
		else
			slots[#slots + 1] = {
				h = h,
				hour = h,
				label = lbl,
				total = 0,
				ok = 0,
				spikes = 0,
				avg = 0,
				avg_ms = 0,
				min = 0,
				min_ms = 0,
				max = 0,
				max_ms = 0,
			}
		end
	end
	local summary = _summarize_node_buckets(win_nmap)

	local spd_cache = read_speed_cache and read_speed_cache() or {}
	return {
		ok = true,
		node_id = nid,
		hours_span = hours_span,
		summary = summary,
		slots = slots,
		timeline = slots,
		speed = spd_cache[nid] or nil,
	}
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

	local function load_node_loc_cache_map()
		local m = {}
		local cf = CACHE_PATH .. "/node_loc.cache"
		if fs.access(cf) then
			for line in (fs.readfile(cf) or ""):gmatch("[^\r\n]+") do
				local enid, ecc, ets = line:match("^([^|]+)|([A-Za-z][A-Za-z])|(%d+)$")
				if enid and ecc and (now_ts <= 0 or ((tonumber(ets) or 0) + 86400) > now_ts) then
					m[enid] = ecc:upper()
				end
			end
		end
		return m
	end

	local function infer_node_region_tag(nid, remarks, loc_map)
		if nid and loc_map and loc_map[nid] then
			return loc_map[nid]
		end
		local r = tostring(remarks or "")
		if r == "" then return "" end
		local rl = " " .. r:lower() .. " "
		if r:find("香港", 1, true) or r:find("🇭🇰", 1, true) or r:find("沪港", 1, true) or r:find("深港", 1, true) or rl:match("[^%a]hk[^%a]") or rl:find("hongkong", 1, true) or rl:find("hong kong", 1, true) then return "HK" end
		if r:find("美国", 1, true) or r:find("🇺🇸", 1, true) or r:find("美西", 1, true) or r:find("洛杉矶", 1, true) or r:find("硅谷", 1, true) or r:find("圣何塞", 1, true) or r:find("西雅图", 1, true) or rl:match("[^%a]usa?[^%a]") then return "US" end
		if r:find("日本", 1, true) or r:find("🇯🇵", 1, true) or r:find("东京", 1, true) or r:find("大阪", 1, true) or rl:match("[^%a]jp[^%a]") or rl:find("japan", 1, true) or rl:find("tokyo", 1, true) then return "JP" end
		if r:find("新加坡", 1, true) or r:find("🇸🇬", 1, true) or r:find("狮城", 1, true) or rl:match("[^%a]sg[^%a]") or rl:find("singapore", 1, true) then return "SG" end
		if r:find("台湾", 1, true) or r:find("🇹🇼", 1, true) or r:find("台北", 1, true) or rl:match("[^%a]tw[^%a]") or rl:find("taiwan", 1, true) then return "TW" end
		if r:find("韩国", 1, true) or r:find("🇰🇷", 1, true) or r:find("首尔", 1, true) or rl:match("[^%a]kr[^%a]") or rl:find("korea", 1, true) then return "KR" end
		if r:find("英国", 1, true) or r:find("🇬🇧", 1, true) or r:find("伦敦", 1, true) or rl:match("[^%a]uk[^%a]") or rl:match("[^%a]gb[^%a]") then return "GB" end
		if r:find("德国", 1, true) or r:find("🇩🇪", 1, true) or r:find("法兰克福", 1, true) or rl:match("[^%a]de[^%a]") or rl:find("germany", 1, true) then return "DE" end
		if r:find("法国", 1, true) or r:find("🇫🇷", 1, true) or r:find("巴黎", 1, true) or rl:match("[^%a]fr[^%a]") then return "FR" end
		if r:find("荷兰", 1, true) or r:find("🇳🇱", 1, true) or r:find("阿姆斯特丹", 1, true) or rl:match("[^%a]nl[^%a]") then return "NL" end
		if r:find("加拿大", 1, true) or r:find("🇨🇦", 1, true) or rl:match("[^%a]ca[^%a]") then return "CA" end
		if r:find("澳大利亚", 1, true) or r:find("澳洲", 1, true) or r:find("🇦🇺", 1, true) or r:find("悉尼", 1, true) or rl:match("[^%a]au[^%a]") then return "AU" end
		return ""
	end

	local loc_map = degraded and load_node_loc_cache_map() or nil
	local cur_region = degraded and infer_node_region_tag(leaf_id, l_rmk, loc_map) or ""
	local fastest_alt = nil
	local fastest_any = nil
	local fastest_same_reg = nil
	if degraded then
		uci_foreach_c("nodes", function(nd)
			local nid = nd[".name"]
			if nid and nid ~= leaf_id and not tostring(nd.protocol or ""):find("^_") and has_valid_node_endpoint(nd) then
				local rmk = nd.remarks or nid
				if not is_failover_info_node(rmk) then
					local st, ms = get_node_passive_health(nid)
					if st == "ok" and ms and ms > 0 then
						local creg = infer_node_region_tag(nid, rmk, loc_map)
						local cand = {
							id = nid,
							remark = rmk,
							ms = ms,
							region = creg,
						}
						if not fastest_any or ms < fastest_any.ms then
							fastest_any = cand
						end
						if cur_region ~= "" and creg == cur_region then
							if not fastest_same_reg or ms < fastest_same_reg.ms then
								fastest_same_reg = cand
							end
						end
					end
				end
			end
		end)
		if fastest_same_reg and (fastest_same_reg.ms <= 320 or (fastest_any and fastest_same_reg.ms <= (fastest_any.ms + 140))) then
			fastest_alt = fastest_same_reg
			fastest_alt.same_region = true
			fastest_alt.region_changed = false
		elseif fastest_any then
			fastest_alt = fastest_any
			fastest_alt.same_region = (cur_region ~= "" and fastest_any.region == cur_region)
			fastest_alt.region_changed = (cur_region ~= "" and fastest_any.region ~= "" and fastest_any.region ~= cur_region)
		end
		if fastest_alt then
			fastest_alt.from_region = cur_region
			fastest_alt.to_region = fastest_alt.region or ""
		end
	end

	return {
		degraded = degraded,
		mode = context_mode,
		shunt_id = shunt_id,
		active_id = leaf_id,
		active_region = cur_region,
		reason = fail_reason,
		steps = steps,
		fastest_alt = fastest_alt,
	}
end

-- Zero-fork loopback ephemeral TCP port allocator (falls back to utils.sh only if nixio.socket is absent)
function alloc_ephemeral_tcp_port(start_port, exclude_map)
	local base = tonumber(start_port) or (49200 + ((tonumber(nixio and nixio.getpid and nixio.getpid()) or 0) % 500) * 2)
	if base < 10000 or base > 64000 then base = 49200 end
	if type(nixio) == "table" and type(nixio.socket) == "function" then
		for offset = 0, 240 do
			local cand = base + offset
			if cand > 65000 then cand = 48000 + (cand % 1000) end
			if not (exclude_map and exclude_map[cand]) then
				local s = nixio.socket("inet", "stream")
				if s then
					local ok_b, bret = pcall(function() return s:bind("127.0.0.1", cand) end)
					pcall(function() s:close() end)
					if ok_b and bret == true then
						return cand
					end
				end
			end
		end
	end
	return tonumber(get_new_port(base, "tcp")) or base
end

function build_bootstrap_direct_dns_server()
	local raw_ddns = trim(tostring(uci_get_c("@global[0]", "direct_dns") or ""))
	local first_ddns = raw_ddns:match("^([^,%s]+)") or ""
	local ddns_ip, ddns_port = nil, 53
	if first_ddns ~= "" then
		local b6, p6 = first_ddns:match("^%[([^%]]+)%][:#](%d+)$")
		if b6 and datatypes.ip6addr(b6) then
			ddns_ip, ddns_port = b6, tonumber(p6) or 53
		elseif datatypes.ip6addr(first_ddns) then
			ddns_ip = first_ddns
		else
			local h4, p4 = first_ddns:match("^([^:#]+)[:#](%d+)$")
			if h4 and datatypes.ip4addr(h4) then
				ddns_ip, ddns_port = h4, tonumber(p4) or 53
			elseif datatypes.ip4addr(first_ddns) then
				ddns_ip = first_ddns
			end
		end
	end
	return {
		tag = "direct",
		type = "udp",
		server = ddns_ip or "223.5.5.5",
		server_port = ddns_port,
		detour = "direct",
	}
end

-- Unified single-instance ephemeral Sing-Box runner (optional check + zero-shell-fork 40ms nixio readiness + guaranteed teardown)
function run_ephemeral_singbox(cfg_or_json, listen_port, opts, worker_fn)
	opts = type(opts) == "table" and opts or {}
	local sb_bin = opts.bin_path or finded_com("sing-box")
	if not sb_bin or sb_bin == "" then
		return { ok = false, stage = "missing_bin", error = "sing-box binary not found." }
	end
	fs.mkdirr("/tmp/etc/kwall_tmp")
	local work_dir = "/tmp/etc/kwall_tmp/eph_" .. tostring((nixio and nixio.getpid and nixio.getpid()) or "0") .. "_" .. gen_random_char(6)
	fs.mkdirr(work_dir)
	local cfg_file = work_dir .. "/cfg.json"
	local err_file = work_dir .. "/sb.err"
	local pid_file = work_dir .. "/sb.pid"
	local cfg_json = (type(cfg_or_json) == "string") and cfg_or_json or (jsonc.stringify(cfg_or_json) or "")

	local function cleanup_ephemeral(sb_pid)
		if sb_pid and sb_pid > 1 then
			if nixio and nixio.kill then pcall(nixio.kill, sb_pid, 9) end
			sys.call("kill -9 " .. tostring(sb_pid) .. " >/dev/null 2>&1")
		end
		if type(opts.extra_files) == "table" then
			for _, ef in ipairs(opts.extra_files) do
				if ef and ef ~= "" then pcall(remove, ef) end
			end
		end
		pcall(remove, work_dir)
	end

	if cfg_json == "" then
		cleanup_ephemeral(nil)
		return { ok = false, stage = "check", error = "Empty config" }
	end
	fs.writefile(cfg_file, cfg_json)

	if opts.precheck ~= false then
		local chk_rc, chk_out = exec_call(util.shellquote(sb_bin) .. " check --disable-color -c " .. util.shellquote(cfg_file))
		if chk_rc ~= 0 then
			local clean_chk = trim(tostring(chk_out or ""):gsub("\27%[[0-9;]*m", "")):sub(1, 240)
			cleanup_ephemeral(nil)
			return { ok = false, stage = "check", error = (clean_chk ~= "" and clean_chk or "sing-box check failed") }
		end
	end

	sys.call(string.format("(%s run --disable-color -c %s >%s 2>&1 & echo $! >%s) </dev/null >/dev/null 2>&1",
		util.shellquote(sb_bin), util.shellquote(cfg_file), util.shellquote(err_file), util.shellquote(pid_file)))
	local sb_pid = tonumber(trim(fs.readfile(pid_file) or ""))
	local port_num = tonumber(listen_port)
	local max_steps = math.max(8, math.ceil((tonumber(opts.ready_timeout_ms) or 2800) / 40))
	local ready = false

	for step = 1, max_steps do
		local s = nixio and nixio.socket and nixio.socket("inet", "stream") or nil
		if s then
			s:setopt("socket", "rcvtimeo", 1)
			s:setopt("socket", "sndtimeo", 1)
			local ok_c = s:connect("127.0.0.1", port_num)
			s:close()
			if ok_c then
				ready = true
				break
			end
		end
		if step >= 2 and sb_pid and sb_pid > 1 then
			local alive = (nixio and nixio.kill) and (nixio.kill(sb_pid, 0) == true)
				or (sys.call("kill -0 " .. tostring(sb_pid) .. " >/dev/null 2>&1") == 0)
			if not alive then break end
		end
		if nixio and nixio.nanosleep then
			nixio.nanosleep(0, 40000000)
		else
			sys.call("sleep 0.05 2>/dev/null || sleep 1")
		end
	end

	if not ready then
		local core_err = ""
		if fs.access(err_file) then
			local raw_err = (fs.readfile(err_file) or ""):gsub("\27%[[0-9;]*m", "")
			for line in raw_err:gmatch("[^\r\n]+") do
				local s = trim(line)
				if s ~= "" then
					core_err = s:gsub("^[%+%-]?%d+%s+%d+:%d+:%d+%s+", ""):gsub("^FATAL%[%d+%]%s*", ""):gsub("^ERROR%[%d+%]%s*", "")
				end
			end
		end
		cleanup_ephemeral(sb_pid)
		return { ok = false, stage = "start", error = core_err }
	end

	local ok_w, res_or_err = pcall(worker_fn, "127.0.0.1", port_num, work_dir)
	cleanup_ephemeral(sb_pid)
	if not ok_w then
		return { ok = false, stage = "worker", error = tostring(res_or_err) }
	end
	return { ok = true, data = res_or_err }
end

-- Shared zero-disconnect physical WAN direct Sing-Box harness (routing_mark = 255 bypasses KWL_OUTPUT & TUN)
function run_underlay_direct_harness(worker_fn)
	local port = alloc_ephemeral_tcp_port(48800 + ((tonumber(nixio and nixio.getpid and nixio.getpid()) or 0) % 400))
	local cfg = {
		log = { disabled = true },
		dns = { servers = { { type = "local", tag = "direct", prefer_go = true } } },
		inbounds = { { type = "mixed", tag = "wan-in", listen = "127.0.0.1", listen_port = port } },
		outbounds = { { type = "direct", tag = "direct-wan", routing_mark = 255 } },
		route = { final = "direct-wan", default_domain_resolver = { server = "direct" } },
	}
	local hres = run_ephemeral_singbox(cfg, port, { precheck = false, ready_timeout_ms = 1200 }, worker_fn)
	if not hres or not hres.ok then
		return nil, (hres and (hres.stage == "missing_bin" and "missing_singbox" or hres.error)) or "harness_failed"
	end
	return hres.data, nil
end

-- Pure-Lua RFC 9000 §6/§14.1 QUIC UDP 443 1200-byte GREASE-version probe over shared SOCKS5 UDP ASSOCIATE session
function probe_socks5_quic_udp443(socks_host, socks_port, timeout_ms)
	local stun = require "luci.kwall.stun_probe"
	local wait_ms = math.max(400, tonumber(timeout_ms) or 1400)
	local sess, serr = stun.open_socks5_udp_session(nixio, socks_host or "127.0.0.1", tonumber(socks_port), math.min(900, wait_ms))
	if not sess then
		return { ok = false, error = tostring(serr or "udp_assoc_unsupported") }
	end

	local dcid = string.char(0x4b, 0x57, 0x4c, 0x51, math.random(0, 255), math.random(0, 255), math.random(0, 255), math.random(0, 255))
	local quic_pkt = string.char(0xc0, 0x1a, 0x2a, 0x3a, 0x4a, 0x08) .. dcid .. string.char(0x00) .. string.rep("\0", 1185)
	local targets = { "104.16.132.229", "172.64.155.209", "104.16.133.229" }
	local function send_probes()
		for _, dst in ipairs(targets) do
			pcall(function() sess:send_stun(dst, 443, quic_pkt) end)
		end
	end

	local t0 = read_monotonic_ms()
	local deadline = t0 + wait_ms
	local poll_in = nixio.poll_flags and nixio.poll_flags("in") or nil
	send_probes()

	local got_ok, rtt_ms, resent = false, nil, false
	while not got_ok do
		local now_ms = read_monotonic_ms()
		local rem = deadline - now_ms
		if rem <= 0 then break end
		if not resent and (now_ms - t0) >= math.floor(wait_ms * 0.45) then
			resent = true
			send_probes()
		end
		if poll_in and nixio.poll then
			pcall(nixio.poll, { { fd = sess.udp, events = poll_in } }, math.min(rem, 120))
		elseif nixio.nanosleep then
			nixio.nanosleep(0, 30000000)
		end
		while true do
			local payload = sess:recv_stun()
			if not payload then break end
			if #payload >= 7 and payload:byte(1) >= 128 then
				got_ok = true
				rtt_ms = math.max(1, read_monotonic_ms() - t0)
				break
			end
		end
	end

	sess.close()
	if got_ok then
		return { ok = true, ms = rtt_ms }
	end
	return { ok = false, reason = "quic_udp443_blocked" }
end


-- [[ r53: Surfboard-Inspired Zero-Side-Effect Helpers (Top 3, Top 5, Top 7, Top 8A/8B) ]]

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

