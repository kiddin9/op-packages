-- Copyright (C) 2026-2027 KWall Team
-- Zero-dependency Pure-Lua 5.1 + nixio RFC 5389 / RFC 5780 STUN & SOCKS5 UDP Associate NAT Type Prober

local M = {}

local DIRECT_GID = 9922

local DEFAULT_STUN_SERVERS = {
	{ host = "stun.syncthing.net", port = 3478, rfc5780 = true },
	{ host = "stun.qq.com", port = 3478, rfc5780 = true },
	{ host = "stun.miwifi.com", port = 3478, rfc5780 = true },
	{ host = "stun.cloudflare.com", port = 3478, rfc5780 = false },
	{ host = "stun.l.google.com", port = 19302, rfc5780 = false },
}

-- Strictly non-CN overseas STUN endpoints for Proxy SOCKS5 UDP path so chnroute/geoip-cn never diverts probes to direct WAN
local PROXY_STUN_SERVERS = {
	{ host = "stun.freeswitch.org", port = 3478, rfc5780 = true },
	{ host = "stun.syncthing.net", port = 3478, rfc5780 = true },
	{ host = "stun.coturn.net", port = 3478, rfc5780 = false },
	{ host = "stun.nextcloud.com", port = 3478, rfc5780 = false },
	{ host = "stun.cloudflare.com", port = 3478, rfc5780 = false },
	{ host = "stun.l.google.com", port = 19302, rfc5780 = false },
}

-- Zero-table-allocation 8-bit XOR for RFC 5389 XOR-MAPPED-ADDRESS (6 bytes per response, 0 heap pressure on require)
local function bxor8(a, b)
	a, b = a % 256, b % 256
	local res, bitval = 0, 1
	while a > 0 or b > 0 do
		local ra, rb = a % 2, b % 2
		if ra ~= rb then res = res + bitval end
		a = (a - ra) / 2
		b = (b - rb) / 2
		bitval = bitval * 2
	end
	return res
end

local function read_monotonic_ms()
	local f = io.open("/proc/uptime", "r")
	if f then
		local line = f:read("*l")
		f:close()
		local up = line and tonumber(line:match("^([%d%.]+)"))
		if up then
			return math.floor(up * 1000)
		end
	end
	return math.floor(os.clock() * 1000)
end

local function random_bytes(n)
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

local function ipv4_to_bytes(ip)
	local a, b, c, d = tostring(ip or ""):match("^(%d+)%.(%d+)%.(%d+)%.(%d+)$")
	a, b, c, d = tonumber(a), tonumber(b), tonumber(c), tonumber(d)
	if not (a and b and c and d) or a > 255 or b > 255 or c > 255 or d > 255 then
		return nil
	end
	return string.char(a, b, c, d), a, b, c, d
end

local function is_fake_or_invalid_public_ipv4(ip)
	local raw, a, b = ipv4_to_bytes(ip)
	if not raw then return true end
	if a == 0 or a == 127 or a >= 224 then return true end
	-- RFC 2544 / Sing-Box FakeIP range 198.18.0.0/15
	if a == 198 and (b == 18 or b == 19) then return true end
	return false
end

local function is_private_or_cgnat_ipv4(ip)
	local raw, a, b = ipv4_to_bytes(ip)
	if not raw then return true end
	if a == 10 or a == 127 or a == 0 then return true end
	if a == 172 and b >= 16 and b <= 31 then return true end
	if a == 192 and b == 168 then return true end
	if a == 100 and b >= 64 and b <= 127 then return true end
	if a == 169 and b == 254 then return true end
	if a == 198 and (b == 18 or b == 19) then return true end
	return false
end

local function u16_be(n)
	n = math.floor(tonumber(n) or 0) % 65536
	return string.char(math.floor(n / 256), n % 256)
end

local function read_u16_be(s, pos)
	local b1, b2 = s:byte(pos, pos + 1)
	if not b2 then return nil end
	return b1 * 256 + b2
end

-- Build RFC 5389 / RFC 5780 STUN Binding Request
-- change_flags: nil/0 = standard Binding Request, 6 = Change IP + Change Port (0x06), 2 = Change Port (0x02)
function M.build_binding_request(txid, change_flags)
	txid = (type(txid) == "string" and #txid == 12) and txid or random_bytes(12)
	local magic = string.char(0x21, 0x12, 0xA4, 0x42)
	local attrs = ""
	if change_flags and change_flags > 0 then
		-- Attribute 0x0003 CHANGE-REQUEST (length 4)
		attrs = string.char(0x00, 0x03, 0x00, 0x04, 0x00, 0x00, 0x00, change_flags % 256)
	end
	local hdr = string.char(0x00, 0x01) .. u16_be(#attrs) .. magic .. txid
	return hdr .. attrs, txid
end

local function decode_stun_addr(pkt, val_pos, attr_len, is_xor)
	if attr_len < 8 then return nil end
	local fam = pkt:byte(val_pos + 1)
	if fam ~= 0x01 then return nil end -- IPv4 only
	local p_hi, p_lo = pkt:byte(val_pos + 2, val_pos + 3)
	local a, b, c, d = pkt:byte(val_pos + 4, val_pos + 7)
	if not d then return nil end
	local port, ip
	if is_xor then
		port = bxor8(p_hi, 0x21) * 256 + bxor8(p_lo, 0x12)
		ip = string.format("%d.%d.%d.%d",
			bxor8(a, 0x21), bxor8(b, 0x12), bxor8(c, 0xA4), bxor8(d, 0x42))
	else
		port = p_hi * 256 + p_lo
		ip = string.format("%d.%d.%d.%d", a, b, c, d)
	end
	if port <= 0 or port > 65535 then return nil end
	return { ip = ip, port = port }
end

-- Parse RFC 5389 / RFC 5780 STUN Binding Success Response (0x0101)
function M.parse_binding_response(pkt, expected_txid)
	if type(pkt) ~= "string" or #pkt < 20 then return nil, "short_packet" end
	local mtype = read_u16_be(pkt, 1)
	if mtype ~= 0x0101 then return nil, "not_binding_response" end
	local mc1, mc2, mc3, mc4 = pkt:byte(5, 8)
	if mc1 ~= 0x21 or mc2 ~= 0x12 or mc3 ~= 0xA4 or mc4 ~= 0x42 then
		return nil, "invalid_magic_cookie"
	end
	local mlen = read_u16_be(pkt, 3)
	local txid = pkt:sub(9, 20)
	if expected_txid and txid ~= expected_txid then
		return nil, "txid_mismatch"
	end
	local limit = math.min(#pkt, 20 + (mlen or 0))
	local pos = 21
	local xor_mapped, plain_mapped, other_addr, changed_addr, resp_origin

	while pos + 3 <= limit do
		local atype = read_u16_be(pkt, pos)
		local alen = read_u16_be(pkt, pos + 2)
		local vpos = pos + 4
		if not alen or (vpos + alen - 1 > limit) then break end
		if atype == 0x0020 or atype == 0x8020 then
			xor_mapped = xor_mapped or decode_stun_addr(pkt, vpos, alen, true)
		elseif atype == 0x0001 then
			plain_mapped = plain_mapped or decode_stun_addr(pkt, vpos, alen, false)
		elseif atype == 0x802c then
			other_addr = decode_stun_addr(pkt, vpos, alen, false)
		elseif atype == 0x0005 then
			changed_addr = decode_stun_addr(pkt, vpos, alen, false)
		elseif atype == 0x802b then
			resp_origin = decode_stun_addr(pkt, vpos, alen, false)
		end
		local padded = alen + ((4 - (alen % 4)) % 4)
		pos = vpos + padded
	end

	local mapped = xor_mapped or plain_mapped
	if not mapped then return nil, "no_mapped_address" end
	return {
		mapped = mapped,
		other = other_addr or changed_addr,
		origin = resp_origin,
		txid = txid,
	}
end

-- Wrap / unwrap RFC 1928 SOCKS5 IPv4 UDP Relay Header
function M.wrap_socks5_udp(dst_ip, dst_port, payload)
	local ip_raw = ipv4_to_bytes(dst_ip)
	if not ip_raw then return nil, "invalid_ipv4" end
	return string.char(0x00, 0x00, 0x00, 0x01) .. ip_raw .. u16_be(dst_port) .. payload
end

function M.unwrap_socks5_udp(dgram)
	if type(dgram) ~= "string" or #dgram < 10 then return nil end
	local frag = dgram:byte(3)
	if frag ~= 0x00 then return nil end -- Fragmented SOCKS5 UDP unsupported/ignored
	local atyp = dgram:byte(4)
	if atyp == 0x01 then
		if #dgram < 10 then return nil end
		local a, b, c, d = dgram:byte(5, 8)
		local p = read_u16_be(dgram, 9)
		return dgram:sub(11), string.format("%d.%d.%d.%d", a, b, c, d), p
	elseif atyp == 0x03 then
		local dlen = dgram:byte(5)
		if not dlen or #dgram < 5 + dlen + 2 then return nil end
		local host = dgram:sub(6, 5 + dlen)
		local p = read_u16_be(dgram, 6 + dlen)
		return dgram:sub(8 + dlen), host, p
	elseif atyp == 0x04 then
		if #dgram < 22 then return nil end
		local p = read_u16_be(dgram, 21)
		return dgram:sub(23), "::", p
	end
	return nil
end

-- Pure-Lua direct UDP DNS A-record resolver (immune to FakeDNS 198.18.0.0/15 hijack)
local function skip_dns_name(pkt, pos)
	local jumps = 0
	while pos <= #pkt and jumps < 16 do
		local b = pkt:byte(pos)
		if not b then return nil end
		if b == 0 then
			return pos + 1
		elseif b >= 192 then
			return pos + 2
		else
			pos = pos + 1 + b
		end
		jumps = jumps + 1
	end
	return nil
end

local function poll_wait(nx, fd, flag_name, timeout_ms)
	local ev = nx.poll_flags(flag_name)
	local ok, ready = pcall(nx.poll, { { fd = fd, events = ev } }, math.max(10, timeout_ms))
	if ok and ready and ready > 0 then
		return true
	end
	return false
end

local function resolve_ipv4_direct_dns(nx, domain, dns_servers, timeout_ms)
	if ipv4_to_bytes(domain) then return domain end
	local labels = {}
	for part in tostring(domain or ""):gmatch("[^%.]+") do
		if #part == 0 or #part > 63 then return nil end
		labels[#labels + 1] = string.char(#part) .. part
	end
	if #labels == 0 then return nil end
	local txid = random_bytes(2)
	local q = txid .. string.char(0x01, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00)
		.. table.concat(labels) .. string.char(0x00, 0x00, 0x01, 0x00, 0x01)

	local ok_s, sock = pcall(nx.socket, "inet", "dgram")
	if not ok_s or not sock then return nil end
	pcall(function() sock:setblocking(false) end)

	local servers = dns_servers or { "223.5.5.5", "119.29.29.29", "1.1.1.1" }
	for _, dip in ipairs(servers) do
		pcall(function() sock:sendto(q, dip, 53) end)
	end

	local deadline = read_monotonic_ms() + (timeout_ms or 450)
	local resolved = nil
	while not resolved do
		local rem = deadline - read_monotonic_ms()
		if rem <= 0 then break end
		if not poll_wait(nx, sock, "in", math.min(rem, 150)) then
			-- keep waiting until deadline
		end
		while true do
			local pkt = sock:recvfrom(1024)
			if not pkt then break end
			if #pkt > 12 and pkt:sub(1, 2) == txid then
				local qd = read_u16_be(pkt, 5) or 0
				local an = read_u16_be(pkt, 7) or 0
				local pos = 13
				for _ = 1, qd do
					pos = skip_dns_name(pkt, pos)
					if not pos or pos + 3 > #pkt then pos = nil; break end
					pos = pos + 4
				end
				if pos then
					for _ = 1, an do
						pos = skip_dns_name(pkt, pos)
						if not pos or pos + 9 > #pkt then break end
						local rtype = read_u16_be(pkt, pos)
						local rdlen = read_u16_be(pkt, pos + 8)
						local rpos = pos + 10
						if not rdlen or rpos + rdlen - 1 > #pkt then break end
						if rtype == 1 and rdlen == 4 then
							local a, b, c, d = pkt:byte(rpos, rpos + 3)
							local cand = string.format("%d.%d.%d.%d", a, b, c, d)
							if not is_fake_or_invalid_public_ipv4(cand) then
								resolved = cand
								break
							end
						end
						pos = rpos + rdlen
					end
				end
			end
			if resolved then break end
		end
	end
	pcall(function() sock:close() end)
	return resolved
end

local function resolve_stun_candidates(nx, custom_servers, dns_servers)
	local list = custom_servers or DEFAULT_STUN_SERVERS
	local resolved, seen_ip = {}, {}
	for _, item in ipairs(list) do
		local host = item.host
		local port = tonumber(item.port) or 3478
		local ip = nil
		if ipv4_to_bytes(host) then
			ip = host
		else
			ip = resolve_ipv4_direct_dns(nx, host, dns_servers, 420)
			if not ip and type(nx.getaddrinfo) == "function" then
				local ok_g, infos = pcall(nx.getaddrinfo, host, "inet", "dgram")
				if ok_g and type(infos) == "table" then
					for _, inf in ipairs(infos) do
						if inf and inf.address and not is_fake_or_invalid_public_ipv4(inf.address) then
							ip = inf.address
							break
						end
					end
				end
			end
		end
		if ip and not seen_ip[ip] then
			seen_ip[ip] = true
			resolved[#resolved + 1] = {
				host = host,
				ip = ip,
				port = port,
				rfc5780 = (item.rfc5780 ~= false),
			}
		end
		if #resolved >= 4 then break end
	end
	return resolved
end

-- Read exact N bytes from non-blocking TCP socket within deadline
local function tcp_recv_exact(nx, tcp, n, deadline_ms)
	local buf = ""
	while #buf < n do
		local rem = deadline_ms - read_monotonic_ms()
		if rem <= 0 then return nil, "tcp_timeout" end
		local chunk = tcp:recv(n - #buf)
		if chunk == "" then
			return nil, "tcp_eof"
		elseif chunk and #chunk > 0 then
			buf = buf .. chunk
		else
			poll_wait(nx, tcp, "in", math.min(rem, 120))
		end
	end
	return buf
end

local function tcp_send_all(nx, tcp, data, deadline_ms)
	local sent = 0
	while sent < #data do
		local rem = deadline_ms - read_monotonic_ms()
		if rem <= 0 then return false, "tcp_send_timeout" end
		local n = tcp:send(data:sub(sent + 1))
		if n and n > 0 then
			sent = sent + n
		else
			poll_wait(nx, tcp, "out", math.min(rem, 120))
		end
	end
	return true
end

-- Establish RFC 1928 SOCKS5 UDP ASSOCIATE session (exported for shared QUIC/STUN/DNS UDP probes)
local function open_socks5_udp_session(nx, socks_host, socks_port, timeout_ms)
	local ok_t, tcp = pcall(nx.socket, "inet", "stream")
	if not ok_t or not tcp then return nil, "socket_create_failed" end
	pcall(function() tcp:setblocking(false) end)

	local deadline = read_monotonic_ms() + (timeout_ms or 1200)
	local ok_c, cret = pcall(function() return tcp:connect(socks_host, tonumber(socks_port)) end)
	if not ok_c then
		pcall(function() tcp:close() end)
		return nil, "socks_connect_failed"
	end
	if cret ~= true then
		local rem = deadline - read_monotonic_ms()
		if rem <= 0 or not poll_wait(nx, tcp, "out", rem) then
			pcall(function() tcp:close() end)
			return nil, "socks_connect_timeout"
		end
		local ok_err, serr = pcall(function() return tcp:getopt("socket", "error") end)
		if ok_err and serr and serr ~= 0 then
			pcall(function() tcp:close() end)
			return nil, "socks_connect_refused"
		end
	end

	-- Greeting: VER=5, NMETHODS=1, NO AUTH (0x00)
	if not tcp_send_all(nx, tcp, string.char(0x05, 0x01, 0x00), deadline) then
		pcall(function() tcp:close() end)
		return nil, "socks_handshake_send_failed"
	end
	local greet = tcp_recv_exact(nx, tcp, 2, deadline)
	if not greet or greet:byte(1) ~= 0x05 or greet:byte(2) ~= 0x00 then
		pcall(function() tcp:close() end)
		return nil, "socks_auth_unsupported"
	end

	-- Request: VER=5, CMD=3 (UDP ASSOCIATE), RSV=0, ATYP=1, 0.0.0.0:0
	local req = string.char(0x05, 0x03, 0x00, 0x01, 0, 0, 0, 0, 0, 0)
	if not tcp_send_all(nx, tcp, req, deadline) then
		pcall(function() tcp:close() end)
		return nil, "socks_assoc_send_failed"
	end

	local hdr = tcp_recv_exact(nx, tcp, 4, deadline)
	if not hdr or hdr:byte(1) ~= 0x05 or hdr:byte(2) ~= 0x00 then
		pcall(function() tcp:close() end)
		return nil, "socks_udp_associate_rejected"
	end

	local atyp = hdr:byte(4)
	local relay_ip, relay_port
	if atyp == 0x01 then
		local body = tcp_recv_exact(nx, tcp, 6, deadline)
		if not body then pcall(function() tcp:close() end); return nil, "socks_short_reply" end
		local a, b, c, d = body:byte(1, 4)
		relay_ip = string.format("%d.%d.%d.%d", a, b, c, d)
		relay_port = read_u16_be(body, 5)
	elseif atyp == 0x03 then
		local lb = tcp_recv_exact(nx, tcp, 1, deadline)
		local dlen = lb and lb:byte(1)
		local body = dlen and tcp_recv_exact(nx, tcp, dlen + 2, deadline)
		if not body then pcall(function() tcp:close() end); return nil, "socks_short_reply" end
		relay_ip = body:sub(1, dlen)
		relay_port = read_u16_be(body, dlen + 1)
	elseif atyp == 0x04 then
		local body = tcp_recv_exact(nx, tcp, 18, deadline)
		if not body then pcall(function() tcp:close() end); return nil, "socks_short_reply" end
		relay_ip = socks_host
		relay_port = read_u16_be(body, 17)
	else
		pcall(function() tcp:close() end)
		return nil, "socks_bad_atyp"
	end

	if not relay_port or relay_port <= 0 then
		pcall(function() tcp:close() end)
		return nil, "socks_invalid_relay_port"
	end
	if relay_ip == "0.0.0.0" or relay_ip == "::" or relay_ip == "::1" or relay_ip == "localhost" or relay_ip == "" or not ipv4_to_bytes(relay_ip) then
		relay_ip = ipv4_to_bytes(socks_host) and socks_host or "127.0.0.1"
	end

	local ok_u, udp = pcall(nx.socket, "inet", "dgram")
	if not ok_u or not udp then
		pcall(function() tcp:close() end)
		return nil, "udp_socket_failed"
	end
	pcall(function() udp:setblocking(false) end)
	pcall(function() udp:bind("0.0.0.0", 0) end)

	return {
		tcp = tcp,
		udp = udp,
		relay_ip = relay_ip,
		relay_port = relay_port,
		send_stun = function(_, dst_ip, dst_port, pkt)
			local wrapped = M.wrap_socks5_udp(dst_ip, dst_port, pkt)
			if not wrapped then return false end
			return udp:sendto(wrapped, relay_ip, relay_port)
		end,
		recv_stun = function(_)
			local dgram = udp:recvfrom(2048)
			if not dgram then return nil end
			return M.unwrap_socks5_udp(dgram)
		end,
		local_ip = function()
			return nil
		end,
		close = function()
			pcall(function() udp:close() end)
			pcall(function() tcp:close() end)
		end,
	}
end
M.open_socks5_udp_session = open_socks5_udp_session

local function open_direct_udp_session(nx, bind_ip)
	local ok_u, udp = pcall(nx.socket, "inet", "dgram")
	if not ok_u or not udp then return nil, "udp_socket_failed" end
	pcall(function() udp:setblocking(false) end)
	local bound_ip = nil
	if bind_ip and bind_ip ~= "" and ipv4_to_bytes(bind_ip) then
		local ok_b, bret = pcall(function() return udp:bind(bind_ip, 0) end)
		if ok_b and bret ~= false then
			bound_ip = bind_ip
		else
			pcall(function() udp:bind("0.0.0.0", 0) end)
		end
	else
		pcall(function() udp:bind("0.0.0.0", 0) end)
	end
	return {
		udp = udp,
		send_stun = function(_, dst_ip, dst_port, pkt)
			return udp:sendto(pkt, dst_ip, tonumber(dst_port))
		end,
		recv_stun = function(_)
			local pkt, sip, sport = udp:recvfrom(2048)
			if not pkt then return nil end
			return pkt, sip, tonumber(sport)
		end,
		local_ip = function()
			if bound_ip then return bound_ip end
			if type(udp.getsockname) == "function" then
				local ok_n, lip = pcall(function() return udp:getsockname() end)
				if ok_n and lip and lip ~= "0.0.0.0" then return lip end
			end
			return nil
		end,
		close = function()
			pcall(function() udp:close() end)
		end,
	}
end

local function stun_transaction(nx, session, dst_ip, dst_port, change_flags, timeout_ms)
	local pkt, txid = M.build_binding_request(nil, change_flags)
	local t0 = read_monotonic_ms()
	local deadline = t0 + (timeout_ms or 700)
	local retried = false

	pcall(function() session:send_stun(dst_ip, dst_port, pkt) end)

	while true do
		local rem = deadline - read_monotonic_ms()
		if rem <= 0 then break end
		if not retried and rem <= math.floor((timeout_ms or 700) / 2) then
			retried = true
			pcall(function() session:send_stun(dst_ip, dst_port, pkt) end)
		end
		poll_wait(nx, session.udp, "in", math.min(rem, 140))
		while true do
			local rpkt, src_ip, src_port = session:recv_stun()
			if not rpkt then break end
			local parsed = M.parse_binding_response(rpkt, txid)
			if parsed then
				parsed.rtt_ms = math.max(1, read_monotonic_ms() - t0)
				parsed.src_ip = src_ip
				parsed.src_port = src_port
				return parsed
			end
		end
	end
	return nil
end

local function build_classification(res)
	if not res.ok then
		res.nat_code = "udp_blocked"
		res.badge_tone = "red"
		res.short_label = "UDP Blocked / Offline"
		res.mapping_behavior = "Unavailable"
		res.filtering_behavior = "Unavailable"
		res.gaming_grade = "UDP unreachable"
		return res
	end
	if res.is_open_internet then
		res.nat_code = "open"
		res.badge_tone = "green"
		res.short_label = "NAT0 · Open Internet"
		res.mapping_behavior = "Direct Mapping (No NAT)"
		res.filtering_behavior = (res.filter_level == "ei") and "Endpoint-Independent Filtering" or "Public IP Firewall Filtered"
		res.gaming_grade = "PS5 Type 1 / Switch NAT A"
		return res
	end
	if res.mapping_level == "symmetric" then
		res.nat_code = "nat4"
		res.badge_tone = "amber"
		res.short_label = "NAT4 · Symmetric"
		res.mapping_behavior = "Address and Port-Dependent Mapping"
		if res.filter_level == "ei" then
			res.filtering_behavior = "Endpoint-Independent Filtering"
		elseif res.filter_level == "ad" then
			res.filtering_behavior = "Address-Dependent Filtering"
		elseif res.filter_level == "apd" then
			res.filtering_behavior = "Address and Port-Dependent Filtering"
		else
			res.filtering_behavior = "Dependent / Unverified"
		end
		res.gaming_grade = "PS5 Type 3 / Switch NAT D (P2P Restricted)"
		return res
	end
	if res.mapping_level == "unverified" and not res.filter_level then
		res.nat_code = "udp_reachable"
		res.badge_tone = "teal"
		res.short_label = "UDP Reachable · Mapping Unverified"
		res.mapping_behavior = "Single-Server STUN (2nd IP Timeout)"
		res.filtering_behavior = "Unverified"
		res.gaming_grade = "UDP Relay Active (2nd STUN IP Needed for NAT Grade)"
		return res
	end

	-- Endpoint-Independent Mapping (Cone)
	res.mapping_behavior = "Endpoint-Independent Mapping"
	if res.filter_level == "ei" then
		res.nat_code = "nat1"
		res.badge_tone = "green"
		res.short_label = "NAT1 · FullCone"
		res.filtering_behavior = "Endpoint-Independent Filtering"
		res.gaming_grade = "PS5 Type 1-2 / Switch NAT A (Optimal P2P)"
	elseif res.filter_level == "ad" then
		res.nat_code = "nat2"
		res.badge_tone = "teal"
		res.short_label = "NAT2 · Address-Restricted Cone"
		res.filtering_behavior = "Address-Dependent Filtering"
		res.gaming_grade = "PS5 Type 2 / Switch NAT B (Good P2P)"
	elseif res.filter_level == "apd" then
		res.nat_code = "nat3"
		res.badge_tone = "teal"
		res.short_label = "NAT3 · Port-Restricted Cone"
		res.filtering_behavior = "Address and Port-Dependent Filtering"
		res.gaming_grade = "PS5 Type 2 / Switch NAT B (Standard Cone)"
	else
		res.nat_code = "cone"
		res.badge_tone = "green"
		res.short_label = "Cone · Endpoint-Independent"
		res.filtering_behavior = "Unverified (Single-IP STUN)"
		res.gaming_grade = "Endpoint-Independent Mapping (P2P Hole-Punch Ready)"
	end
	return res
end

-- Execute full 2-stage RFC 5389/5780 STUN probe over a given mode ("direct" or "proxy")
function M.probe_single_path(mode, opts)
	opts = opts or {}
	local nx = opts.nixio or _G.nixio or require("nixio")
	local candidates = opts.candidates or resolve_stun_candidates(nx, opts.stun_servers, opts.dns_servers)
	if #candidates == 0 then
		return build_classification({ ok = false, mode = mode, error = "stun_dns_failed" })
	end

	local session, serr
	if mode == "proxy" then
		if not opts.socks_host or not opts.socks_port then
			return build_classification({ ok = false, mode = mode, error = "proxy_socks_inactive" })
		end
		session, serr = open_socks5_udp_session(nx, opts.socks_host, opts.socks_port, opts.timeout_ms or 1100)
	else
		session, serr = open_direct_udp_session(nx, opts.bind_ip)
	end
	if not session then
		return build_classification({ ok = false, mode = mode, error = serr or "session_open_failed" })
	end

	local timeout_ms = tonumber(opts.stun_timeout_ms) or 700
	local s1, r1 = nil, nil
	local start_idx = 1
	for idx, cand in ipairs(candidates) do
		local resp = stun_transaction(nx, session, cand.ip, cand.port, 0, timeout_ms)
		if resp and resp.mapped then
			s1 = cand
			r1 = resp
			start_idx = idx
			break
		end
	end

	if not s1 or not r1 then
		session:close()
		return build_classification({ ok = false, mode = mode, error = "udp_timeout" })
	end

	local map1 = r1.mapped
	local lip = opts.bind_ip or session:local_ip()
	local is_open = (mode == "direct" and lip and lip == map1.ip and not is_private_or_cgnat_ipv4(lip))

	-- Stage A: Mapping Behavior Check using a 2nd distinct destination IP from the SAME UDP socket/session
	local r2 = nil
	if r1.other and r1.other.ip and r1.other.ip ~= s1.ip then
		-- RFC 5780 Test II: send plain Binding Request to OTHER-ADDRESS IP on primary port
		r2 = stun_transaction(nx, session, r1.other.ip, s1.port, 0, timeout_ms)
		if not r2 and r1.other.port and r1.other.port ~= s1.port then
			r2 = stun_transaction(nx, session, r1.other.ip, r1.other.port, 0, timeout_ms)
		end
	end
	if not r2 then
		for idx = 1, #candidates do
			if idx ~= start_idx and candidates[idx].ip ~= s1.ip then
				local cand2 = candidates[idx]
				local resp2 = stun_transaction(nx, session, cand2.ip, cand2.port, 0, timeout_ms)
				if resp2 and resp2.mapped then
					r2 = resp2
					break
				end
			end
		end
	end

	local mapping_level = "unverified"
	local public_addr2 = nil
	if r2 and r2.mapped then
		public_addr2 = r2.mapped.ip .. ":" .. tostring(r2.mapped.port)
		if r2.mapped.port ~= map1.port or r2.mapped.ip ~= map1.ip then
			mapping_level = "symmetric"
		else
			mapping_level = "ei"
		end
	end

	-- Stage B: Filtering Behavior Check via RFC 5780 CHANGE-REQUEST if server advertised dual-IP OTHER-ADDRESS
	local filter_level = nil
	local rfc5780_server = nil
	local rfc5780_resp = nil
	if r1.other and r1.other.ip and r1.other.ip ~= s1.ip and r1.other.port and r1.other.port ~= s1.port then
		rfc5780_server = s1
		rfc5780_resp = r1
	else
		-- Check if another candidate in our list supports dual-IP OTHER-ADDRESS
		for idx = 1, #candidates do
			if idx ~= start_idx and candidates[idx].rfc5780 then
				local cr = stun_transaction(nx, session, candidates[idx].ip, candidates[idx].port, 0, 520)
				if cr and not r2 and cr.mapped and candidates[idx].ip ~= s1.ip then
					public_addr2 = cr.mapped.ip .. ":" .. tostring(cr.mapped.port)
					if cr.mapped.port ~= map1.port or cr.mapped.ip ~= map1.ip then
						mapping_level = "symmetric"
					else
						mapping_level = "ei"
					end
				end
				if cr and cr.other and cr.other.ip ~= candidates[idx].ip and cr.other.port ~= candidates[idx].port then
					rfc5780_server = candidates[idx]
					rfc5780_resp = cr
					break
				end
			end
		end
	end

	if rfc5780_server and rfc5780_resp then
		local filter_wait = tonumber(opts.filter_timeout_ms) or 560
		local function changed_origin_ok(f_resp, need_diff_ip, need_diff_port)
			if not f_resp then return false, false end
			local o_ip = (f_resp.origin and f_resp.origin.ip) or ((mode == "direct") and f_resp.src_ip or nil)
			local o_port = (f_resp.origin and f_resp.origin.port) or ((mode == "direct") and f_resp.src_port or nil)
			if o_ip == "0.0.0.0" or o_ip == "::" or o_ip == "127.0.0.1" then o_ip = nil end
			if need_diff_ip and o_ip and o_ip == rfc5780_server.ip then return false, true end
			if need_diff_port and o_port and tonumber(o_port) == tonumber(rfc5780_server.port) then return false, true end
			return true, false
		end
		-- Test II (Filtering): Request response from alternate IP AND alternate port (0x06)
		local f_ei = stun_transaction(nx, session, rfc5780_server.ip, rfc5780_server.port, 0x06, filter_wait)
		local ei_ok, ei_ignored = changed_origin_ok(f_ei, true, true)
		if ei_ok then
			filter_level = "ei"
			if mapping_level == "unverified" then mapping_level = "ei" end
		elseif not ei_ignored then
			-- Test III (Filtering): Request response from primary IP and alternate port (0x02)
			local f_ad = stun_transaction(nx, session, rfc5780_server.ip, rfc5780_server.port, 0x02, filter_wait)
			local ad_ok, ad_ignored = changed_origin_ok(f_ad, false, true)
			if ad_ok then
				filter_level = "ad"
			elseif not ad_ignored then
				filter_level = "apd"
			end
		end
	end

	session:close()
	return build_classification({
		ok = true,
		mode = mode,
		is_open_internet = is_open,
		mapping_level = mapping_level,
		filter_level = filter_level,
		public_ip = map1.ip,
		public_port = map1.port,
		public_addr = map1.ip .. ":" .. tostring(map1.port),
		public_addr_alt = public_addr2,
		rtt_ms = r1.rtt_ms,
		stun_server = s1.host .. ":" .. tostring(s1.port),
		rfc5780_verified = (filter_level ~= nil),
	})
end

local function detect_physical_wan_ipv4(sys)
	if not sys or type(sys.exec) ~= "function" then return nil end
	local out = sys.exec("ip -4 route get 223.5.5.5 2>/dev/null") or ""
	if out:find("kwl%-tun") or out:find("utun") or out:find("tun") then
		-- Query ubus wan interface directly so TUN default route never masks physical WAN IP
		local ubus_ip = sys.exec("ubus call network.interface.wan status 2>/dev/null | jsonfilter -qe '@[\"ipv4-address\"][0].address' 2>/dev/null") or ""
		ubus_ip = ubus_ip:gsub("%s+", "")
		if ipv4_to_bytes(ubus_ip) then return ubus_ip end
		return nil
	end
	local src = out:match("src%s+(%d+%.%d+%.%d+%.%d+)")
	if src and ipv4_to_bytes(src) then return src end
	return nil
end

-- Execute Direct WAN (under DIRECT_GID=9922 forked child) and Active Proxy (SOCKS5 UDP Associate) concurrently
function M.run_dual_probe(api, opts)
	opts = opts or {}
	local nx = opts.nixio or (api and api.nixio) or require("nixio")
	local jsonc = (api and api.jsonc) or require("luci.jsonc")
	local sys = (api and api.sys) or require("luci.sys")

	local g_enabled = api and (api.uci_get_c("@global[0]", "enabled") == "1") or false
	local g_socks = api and api.get_cache_var("GLOBAL_SOCKS_server") or opts.socks_server or ""
	local socks_host, socks_port = tostring(g_socks):match("^([^:]+):(%d+)$")
	if socks_host == "0.0.0.0" then socks_host = "127.0.0.1" end
	local proxy_ready = (g_enabled and socks_host and socks_port ~= nil)
	if opts.socks_host and opts.socks_port then
		socks_host, socks_port = opts.socks_host, opts.socks_port
		proxy_ready = true
	end

	local wan_ip = opts.bind_ip or detect_physical_wan_ipv4(sys)

	-- Resolve STUN server IPs once under DIRECT_GID child or direct UDP DNS so FakeDNS never interferes
	local direct_res, proxy_res
	local can_fork = (type(nx.fork) == "function" and type(nx.pipe) == "function")

	if can_fork then
		local rfd, wfd = nx.pipe()
		if rfd and wfd then
			local pid = nx.fork()
			if pid == 0 then
				rfd:close()
				if type(nx.setgid) == "function" then
					pcall(nx.setgid, DIRECT_GID)
				end
				local cands = opts.candidates or resolve_stun_candidates(nx, opts.stun_servers, opts.dns_servers)
				local proxy_cands = opts.proxy_candidates or opts.candidates or (opts.stun_servers and cands) or resolve_stun_candidates(nx, opts.proxy_stun_servers or PROXY_STUN_SERVERS, opts.dns_servers)
				-- Stream FakeDNS-immune real overseas STUN candidate IPs immediately so parent can start Proxy probe concurrently
				wfd:write((jsonc.stringify(proxy_cands or {}) or "[]") .. "\n")
				local dres = M.probe_single_path("direct", {
					nixio = nx,
					bind_ip = wan_ip,
					candidates = cands,
					stun_timeout_ms = opts.stun_timeout_ms,
					filter_timeout_ms = opts.filter_timeout_ms,
				})
				wfd:write((jsonc.stringify(dres or {}) or "{}") .. "\n")
				wfd:close()
				os.exit(0)
			elseif pid and pid > 0 then
				wfd:close()
				local raw_buf = ""
				local p_cands = opts.candidates
				while not raw_buf:find("\n", 1, true) do
					local chunk = rfd:read(2048)
					if not chunk or #chunk == 0 then break end
					raw_buf = raw_buf .. chunk
				end
				local nl = raw_buf:find("\n", 1, true)
				local rest_buf = ""
				if nl then
					local line1 = raw_buf:sub(1, nl - 1)
					rest_buf = raw_buf:sub(nl + 1)
					local parsed_c = jsonc.parse(line1)
					if not p_cands and type(parsed_c) == "table" and #parsed_c > 0 then
						p_cands = parsed_c
					end
				end
				if proxy_ready then
					proxy_res = M.probe_single_path("proxy", {
						nixio = nx,
						socks_host = socks_host,
						socks_port = tonumber(socks_port),
						candidates = p_cands,
						stun_timeout_ms = opts.stun_timeout_ms or 850,
						filter_timeout_ms = opts.filter_timeout_ms or 650,
					})
				end
				local chunks = { rest_buf }
				while true do
					local buf = rfd:read(4096)
					if not buf or #buf == 0 then break end
					chunks[#chunks + 1] = buf
				end
				rfd:close()
				if type(nx.waitpid) == "function" then
					pcall(nx.waitpid, pid)
				end
				local line2 = table.concat(chunks):gsub("^%s+", ""):gsub("%s+$", "")
				local parsed_d = (line2 ~= "") and jsonc.parse(line2) or nil
				if type(parsed_d) == "table" and parsed_d.mode == "direct" then
					direct_res = parsed_d
				end
			else
				rfd:close()
				wfd:close()
			end
		end
	end

	if not direct_res then
		local cands = opts.candidates or resolve_stun_candidates(nx, opts.stun_servers, opts.dns_servers)
		direct_res = M.probe_single_path("direct", {
			nixio = nx,
			bind_ip = wan_ip,
			candidates = cands,
			stun_timeout_ms = opts.stun_timeout_ms,
			filter_timeout_ms = opts.filter_timeout_ms,
		})
		if proxy_ready and not proxy_res then
			local proxy_cands = opts.proxy_candidates or opts.candidates or (opts.stun_servers and cands) or resolve_stun_candidates(nx, opts.proxy_stun_servers or PROXY_STUN_SERVERS, opts.dns_servers)
			proxy_res = M.probe_single_path("proxy", {
				nixio = nx,
				socks_host = socks_host,
				socks_port = tonumber(socks_port),
				candidates = proxy_cands,
				stun_timeout_ms = opts.stun_timeout_ms or 850,
				filter_timeout_ms = opts.filter_timeout_ms or 650,
			})
		end
	end

	return {
		ok = true,
		proxy_active = proxy_ready,
		direct = direct_res,
		proxy = proxy_res or {
			ok = false,
			mode = "proxy",
			nat_code = "inactive",
			badge_tone = "slate",
			short_label = "Proxy Inactive",
			mapping_behavior = "Proxy service or local SOCKS UDP relay is not running",
			filtering_behavior = "--",
			gaming_grade = "--",
		},
	}
end

-- Fast per-node / batch SOCKS5 UDP Associate connectivity & RTT prober (STUN + DNS UDP dual-packet)
function M.resolve_stun_candidates_fast(nx)
	nx = nx or require("nixio")
	return resolve_stun_candidates(nx, {
		{ host = "stun.cloudflare.com", port = 3478, rfc5780 = false },
		{ host = "stun.l.google.com", port = 19302, rfc5780 = false },
		{ host = "stun.freeswitch.org", port = 3478, rfc5780 = true },
		{ host = "stun.syncthing.net", port = 3478, rfc5780 = true },
	}, { "223.5.5.5", "119.29.29.29", "1.1.1.1" })
end

function M.probe_socks5_udp_fast(socks_host, socks_port, opts)
	opts = opts or {}
	local nx = opts.nixio or require("nixio")
	local timeout_ms = tonumber(opts.timeout_ms) or 1500
	local sess, err = open_socks5_udp_session(nx, socks_host or "127.0.0.1", tonumber(socks_port), math.min(900, timeout_ms))
	if not sess then
		return { ok = false, code = "assoc_fail", error = tostring(err or "udp_associate_failed") }
	end

	local cands = opts.candidates
	if type(cands) ~= "table" or #cands == 0 then
		cands = M.resolve_stun_candidates_fast(nx)
	end

	local start_ms = read_monotonic_ms()
	local deadline = start_ms + timeout_ms

	-- Build 1 RFC 5389 STUN Binding Request + 1 standard 29-byte DNS UDP query (8.8.8.8:53 www.google.com)
	local stun_txid = random_bytes(12)
	local stun_pkt = string.char(0x00, 0x01, 0x00, 0x00, 0x21, 0x12, 0xA4, 0x42) .. stun_txid
	local dns_txid = random_bytes(2)
	local dns_pkt = dns_txid
		.. string.char(0x01, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00)
		.. string.char(0x03) .. "www" .. string.char(0x06) .. "google" .. string.char(0x03) .. "com"
		.. string.char(0x00, 0x00, 0x01, 0x00, 0x01)

	local function fire_probes()
		for i = 1, math.min(2, #cands) do
			local c = cands[i]
			if c and c.ip then
				pcall(function() sess:send_stun(c.ip, tonumber(c.port) or 3478, stun_pkt) end)
			end
		end
		pcall(function() sess:send_stun("8.8.8.8", 53, dns_pkt) end)
	end

	fire_probes()
	local resent = false
	local result = nil

	while not result do
		local now_ms = read_monotonic_ms()
		local rem = deadline - now_ms
		if rem <= 0 then break end
		if not resent and (now_ms - start_ms) >= math.floor(timeout_ms * 0.45) then
			resent = true
			fire_probes()
		end
		poll_wait(nx, sess.udp, "in", math.min(rem, 120))
		while true do
			local payload, src_ip, src_port = sess:recv_stun()
			if not payload then break end
			local rtt = math.max(1, read_monotonic_ms() - start_ms)
			-- Check STUN Binding Success Response (0x0101 + magic cookie + matching 12-byte txid)
			if #payload >= 20 and payload:byte(1) == 0x01 and payload:byte(2) == 0x01
				and payload:sub(9, 20) == stun_txid then
				result = {
					ok = true,
					ms = rtt,
					mode = "STUN",
					relay = tostring(src_ip or "") .. ":" .. tostring(src_port or ""),
				}
				break
			end
			-- Check DNS UDP Response (matching 2-byte txid + QR=1 + ANCOUNT>=1)
			if #payload >= 12 and payload:sub(1, 2) == dns_txid then
				local flags_hi = payload:byte(3) or 0
				local an_cnt = ((payload:byte(7) or 0) * 256) + (payload:byte(8) or 0)
				if flags_hi >= 128 and an_cnt >= 1 then
					result = {
						ok = true,
						ms = rtt,
						mode = "DNS",
						relay = "8.8.8.8:53",
					}
					break
				end
			end
		end
	end

	sess.close()
	if result then
		return result
	end
	local ok_i18n, i18n = pcall(require, "luci.i18n")
	return { ok = false, code = "udp_timeout", error = (ok_i18n and i18n and i18n.translate and i18n.translate("UDP Timeout")) or "UDP Timeout" }
end

return M
