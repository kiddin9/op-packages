-- Copyright (C) 2026 kiddin9
-- Lazy-loaded KWall API extension module (transparently mounted into luci.kwall.api)
local _M = require "luci.kwall.api"
local com = _M._com
local is_placeholder_node_addr = _M._is_placeholder_node_addr
setfenv(1, _M)
local _MD5_XOR8, _MD5_K_LO, _MD5_K_HI, _MD5_S
local function _init_md5_tables()
	if _MD5_XOR8 then return end
	_MD5_XOR8 = {}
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
	_MD5_K_LO, _MD5_K_HI = {}, {}
	for i = 1, 64 do
		local v = math.floor(math.abs(math.sin(i)) * 4294967296)
		_MD5_K_HI[i] = math.floor(v / 65536) % 65536
		_MD5_K_LO[i] = v % 65536
	end
	_MD5_S = {
		7,12,17,22, 7,12,17,22, 7,12,17,22, 7,12,17,22,
		5, 9,14,20, 5, 9,14,20, 5, 9,14,20, 5, 9,14,20,
		4,11,16,23, 4,11,16,23, 4,11,16,23, 4,11,16,23,
		6,10,15,21, 6,10,15,21, 6,10,15,21, 6,10,15,21,
	}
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
function _md5_string_pure(str)
	_init_md5_tables()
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
	elseif kind == "rand_token" then
		local alphabet = "ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789"
		local len = tonumber(param) or 16
		if len < 8 then len = 8 elseif len > 48 then len = 48 end
		local raw_b = read_urandom_bytes(len)
		local out_c = {}
		for i = 1, len do
			local idx = (raw_b:byte(i) % #alphabet) + 1
			out_c[i] = alphabet:sub(idx, idx)
		end
		return { ok = true, kind = kind, value = table.concat(out_c) }
	elseif kind == "tls_keypair" then
		if not sb or sb == "" then
			return { ok = false, message = i18n.translate("Sing-Box binary not found.") }
		end
		local sni = (param ~= "" and param:match("^[A-Za-z0-9%.%-]+$") and not param:find("^%-")) and param or "www.bing.com"
		local out = sys.exec(string.format("%s generate tls-keypair %s -m 120 2>/dev/null", util.shellquote(sb), util.shellquote(sni))) or ""
		if not out:find("BEGIN CERTIFICATE", 1, true) then
			out = sys.exec(string.format("%s generate tls-keypair %s 2>/dev/null", util.shellquote(sb), util.shellquote(sni))) or ""
		end
		local cert = out:match("(%-%-%-%-%-BEGIN CERTIFICATE%-%-%-%-%-[%s%S]-%-%-%-%-%-END CERTIFICATE%-%-%-%-%-)")
		local priv_k = out:match("(%-%-%-%-%-BEGIN [A-Z ]*PRIVATE KEY%-%-%-%-%-[%s%S]-%-%-%-%-%-END [A-Z ]*PRIVATE KEY%-%-%-%-%-)")
		if cert and priv_k then
			return { ok = true, kind = kind, certificate = trim(cert), private_key = trim(priv_k), sni = sni }
		end
		return { ok = false, message = i18n.translate("Failed to generate self-signed TLS certificate.") }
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
					if vt ~= "" and _is_valid_node_ref(vt, valid_all_nodes, allow_socks and valid_socks or nil) then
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
			if pid:match("^%d+$") and fs.access("/proc/" .. pid .. "/cmdline") then
				local cmdl = fs.readfile("/proc/" .. pid .. "/cmdline") or ""
				if cmdl:find("tcpdump", 1, true) then
					st.running = true
					st.left_sec = math.max(0, (tonumber(tbl.until_ts) or 0) - (os.time() or 0))
				end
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
	-- Fuse 2 & 3: `-s 160 -c 1500` (~250KB headers-only, hard < 2MB) + detached watchdog tracking exact tcpdump PID
	local inner_cap = string.format("%s -n -i any -s 160 -c 1500 -w %s %s",
		util.shellquote(cap.tcpdump_bin),
		util.shellquote(PCAP_OUTPUT_FILE),
		util.shellquote(cap.bpf)
	)
	local cmd = string.format(
		"%s </dev/null >/dev/null 2>&1 & _tp=$!; ( sleep %d; kill $_tp 2>/dev/null; sleep 1; kill -9 $_tp 2>/dev/null ) </dev/null >/dev/null 2>&1 & echo $_tp",
		inner_cap, dur
	)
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
				if cmdl:find("tcpdump", 1, true) and cmdl:find(PCAP_OUTPUT_FILE, 1, true) then
					sys.call("kill " .. pid .. " >/dev/null 2>&1")
					for _ = 1, 5 do
						if not fs.access("/proc/" .. pid .. "/cmdline") then break end
						pcall(nixio.nanosleep, 0, 40000000)
					end
					if fs.access("/proc/" .. pid .. "/cmdline") then
						sys.call("kill -9 " .. pid .. " >/dev/null 2>&1")
					end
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
