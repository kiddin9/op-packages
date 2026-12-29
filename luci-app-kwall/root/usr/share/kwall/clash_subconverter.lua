#!/usr/bin/lua

-- Copyright(c): lwbwrt 2025–2027

local api = require("luci.kwall.api")
local base64 = api.base64Encode
local json = api.jsonc

local domain_redir = {}

local function urlencode(value)
	return api.UrlEncode(value == nil and "" or tostring(value))
end

local function add_param(params, key, value)
	if value ~= nil and value ~= "" then
		if type(value) == "boolean" then value = value and "1" or "0" end
		params[#params + 1] = key .. "=" .. urlencode(value)
	end
end

local function build_ech(node)
	local opts = node["ech-opts"]
	if type(opts) ~= "table" or opts.enable ~= true then return nil end
	if opts.config and opts.config ~= "" then return opts.config end
	local name = opts["query-server-name"]
	if not name or name == "" then name = node.servername or node.sni or node.server end
	if name == "" then name = node.server end
	return name .. "+https://223.5.5.5/dns-query"
end

local function bandwidth_mbps(value)
	if value == nil then return nil end
	local number = tonumber(value)
	if number then return number end
	local amount, prefix, unit = tostring(value):match("^%s*(%d+)%s*([KMGT]?)([Bb])ps%s*$")
	local scales = { [""] = 1, K = 1000, M = 1000000, G = 1000000000, T = 1000000000000 }
	if not amount then return nil end
	return tonumber(amount) * scales[prefix] * (unit == "B" and 8 or 1) / 1000000
end

local function inherit(base, overrides)
	local result = {}
	for key, value in pairs(base or {}) do result[key] = value end
	for key, value in pairs(overrides or {}) do result[key] = value end
	return result
end

local function build_xhttp_extra(opts)
	if type(opts) ~= "table" then return {} end
	local extra = {}
	if type(opts.raw_xray_extra) == "table" then
		extra = inherit(opts.raw_xray_extra)
	end
	local fields = {
		headers = "headers", ["x-padding-bytes"] = "xPaddingBytes", xPaddingBytes = "xPaddingBytes",
		["no-grpc-header"] = "noGRPCHeader", noGRPCHeader = "noGRPCHeader",
		["no-sse-header"] = "noSSEHeader", noSSEHeader = "noSSEHeader",
		["x-padding-obfs-mode"] = "xPaddingObfsMode", xPaddingObfsMode = "xPaddingObfsMode",
		["x-padding-key"] = "xPaddingKey", xPaddingKey = "xPaddingKey",
		["x-padding-header"] = "xPaddingHeader", xPaddingHeader = "xPaddingHeader",
		["x-padding-placement"] = "xPaddingPlacement", xPaddingPlacement = "xPaddingPlacement",
		["x-padding-method"] = "xPaddingMethod", xPaddingMethod = "xPaddingMethod",
		["uplink-http-method"] = "uplinkHTTPMethod", uplinkHTTPMethod = "uplinkHTTPMethod",
		["session-placement"] = "sessionIDPlacement", sessionPlacement = "sessionIDPlacement",
		["session-key"] = "sessionIDKey", sessionKey = "sessionIDKey",
		["session-table"] = "sessionIDTable", ["session-id-table"] = "sessionIDTable", sessionIDTable = "sessionIDTable",
		["session-length"] = "sessionIDLength", ["session-id-length"] = "sessionIDLength", sessionIDLength = "sessionIDLength",
		["seq-placement"] = "seqPlacement", seqPlacement = "seqPlacement",
		["seq-key"] = "seqKey", seqKey = "seqKey",
		["uplink-data-placement"] = "uplinkDataPlacement", uplinkDataPlacement = "uplinkDataPlacement",
		["uplink-data-key"] = "uplinkDataKey", uplinkDataKey = "uplinkDataKey",
		["uplink-chunk-size"] = "uplinkChunkSize", uplinkChunkSize = "uplinkChunkSize",
		["sc-max-each-post-bytes"] = "scMaxEachPostBytes", scMaxEachPostBytes = "scMaxEachPostBytes",
		["sc-min-posts-interval-ms"] = "scMinPostsIntervalMs", scMinPostsIntervalMs = "scMinPostsIntervalMs",
		["sc-max-buffered-posts"] = "scMaxBufferedPosts", scMaxBufferedPosts = "scMaxBufferedPosts",
		["sc-stream-up-server-secs"] = "scStreamUpServerSecs", scStreamUpServerSecs = "scStreamUpServerSecs",
		["server-max-header-bytes"] = "serverMaxHeaderBytes", serverMaxHeaderBytes = "serverMaxHeaderBytes",
	}
	for source, target in pairs(fields) do
		if opts[source] ~= nil then extra[target] = opts[source] end
	end
	if type(extra.headers) == "table" then
		extra.headers = next(extra.headers) and inherit(extra.headers) or nil
	end
	local reuse = opts["reuse-settings"] or opts.xmux
	if type(reuse) == "table" then
		local xmux = {}
		local ranges = {
			["max-concurrency"] = "maxConcurrency", maxConcurrency = "maxConcurrency",
			["max-connections"] = "maxConnections", maxConnections = "maxConnections",
			["c-max-reuse-times"] = "cMaxReuseTimes", cMaxReuseTimes = "cMaxReuseTimes",
			["h-max-request-times"] = "hMaxRequestTimes", hMaxRequestTimes = "hMaxRequestTimes",
			["h-max-reusable-secs"] = "hMaxReusableSecs", hMaxReusableSecs = "hMaxReusableSecs",
		}
		for source, target in pairs(ranges) do
			local value = reuse[source]
			if value ~= nil then xmux[target] = tonumber(value) or value end
		end
		xmux.hKeepAlivePeriod = tonumber(reuse["h-keep-alive-period"] or reuse.hKeepAlivePeriod)
		if next(xmux) then extra.xmux = xmux end
	end
	return extra
end

local function host_format(host)
	if not host then return "" end
	local str = host:match("%[(.-)%]") or host
	if api.datatypes.ip6addr(str) then
		return "[" .. str .. "]"
	end
	return host
end

local function build_alpn(alpn)   -- 排序+去重
	if not alpn then return nil end

	local seen = {}
	local order = { "h3", "h2", "http/1.1" }

	if type(alpn) == "table" then
		for _, v in ipairs(alpn) do
			if v then seen[v] = true end
		end
	else
		seen[tostring(alpn)] = true
	end

	local t = {}
	for _, v in ipairs(order) do
		if seen[v] then table.insert(t, v) end
	end

	if #t == 0 then return nil end
	return table.concat(t, ",")
end

local function build_common(node)
	local o = {}

	o.server = host_format(node.server)
	o.port = node.port
	o.name = node.name

	-- ===== TLS =====
	o.tls = {}

	if node["reality-opts"] then
		o.tls.security = "reality"
		o.tls.pbk = node["reality-opts"]["public-key"]
		o.tls.sid = node["reality-opts"]["short-id"]
		o.tls.spx = node["reality-opts"]["spider-x"]
		o.tls.pqv = node["reality-opts"]["mldsa65-verify"]
		if node["reality-opts"]["support-x25519mlkem768"] ~= nil then
			o.tls.rpq = node["reality-opts"]["support-x25519mlkem768"] and "1" or "0"
		end
	elseif node.tls then
		o.tls.security = "tls"
	end

	o.tls.sni = node.servername or node.sni
	o.tls.fp = node["client-fingerprint"]
	o.tls.pcs = node.fingerprint
	o.tls.spki = node["spki-fingerprint"]
	o.tls.vcn = node["name-cert-verify"]
	o.tls.insecure = node["skip-cert-verify"] == true

	o.tls.alpn = build_alpn(node.alpn)

	o.tls.ech = build_ech(node)

	-- ===== transport =====
	o.transport = {}
	local net = tostring(node.network or "tcp"):lower()
	if net == "raw" then net = "tcp" end
	o.transport.type = net

	local function join_list(v)
		if type(v) == "table" then
			local res = {}
			for _, it in ipairs(v) do
				if it and tostring(it) ~= "" then res[#res + 1] = tostring(it) end
			end
			return #res > 0 and table.concat(res, ",") or nil
		end
		return (v and tostring(v) ~= "") and tostring(v) or nil
	end
	local function find_host_header(hdrs)
		if type(hdrs) ~= "table" then return nil end
		for hk, hv in pairs(hdrs) do
			if type(hk) == "string" and hk:lower() == "host" then
				return join_list(hv)
			end
		end
		return nil
	end

	if net == "ws" then
		local opts = node["ws-opts"]
		if opts then
			local path = opts.path or "/"
			if opts["v2ray-http-upgrade"] ~= true and opts["max-early-data"] then
				path = path .. (path:find("?", 1, true) and "&ed=" or "?ed=") .. opts["max-early-data"]
			end
			if opts["v2ray-http-upgrade"] ~= true and opts["early-data-header-name"] then
				path = path .. (path:find("?", 1, true) and "&eh=" or "?eh=") .. opts["early-data-header-name"]
			end
			o.transport.path = path
			o.transport.host = opts.host or find_host_header(opts.headers)
			if opts["v2ray-http-upgrade"] == true then o.transport.type = "httpupgrade" end
		end

	elseif net == "httpupgrade" then
		local opts = node["httpupgrade-opts"] or node["ws-opts"]
		if opts then
			o.transport.path = opts.path or "/"
			o.transport.host = opts.host or find_host_header(opts.headers)
		end

	elseif net == "grpc" then
		local opts = node["grpc-opts"]
		if opts then
			o.transport.serviceName = opts["grpc-service-name"]
			o.transport.mode = opts["grpc-mode"]
			o.transport.authority = opts.authority
		end

	elseif net == "http" then
		-- Use TCP + HTTP camouflage so each core selects its matching transport.
		o.transport.type = "tcp"
		o.transport.headerType = "http"
		o.transport.host = node.server
		o.transport.path = "/"
		local opts = node["http-opts"]
		if opts then
			o.transport.host = join_list(opts.host) or find_host_header(opts.headers) or o.transport.host
			o.transport.path = join_list(opts.path) or o.transport.path
		end

	elseif net == "h2" then
		local opts = node["h2-opts"]
		if opts then
			o.transport.host = join_list(opts.host)
			o.transport.path = opts.path
		end

	elseif net == "kcp" or net == "mkcp" then
		o.transport.type = "kcp"
		local opts = node["kcp-opts"]
		if opts then
			o.transport.headerType = opts.headerType
			o.transport.seed = opts.seed
			o.transport.kcp_mtu = opts.mtu
			o.transport.kcp_tti = opts.tti
			o.transport.kcp_up = opts.uplinkCapacity
			o.transport.kcp_down = opts.downlinkCapacity
			o.transport.kcp_cong = opts.congestion and "1" or nil
			o.transport.kcp_rbuf = opts.readBufferSize
			o.transport.kcp_wbuf = opts.writeBufferSize
		end

	elseif net == "quic" then
		local opts = node["quic-opts"]
		if opts then
			o.transport.headerType = opts.headerType
			o.transport.quicSecurity = opts.security
			o.transport.key = opts.key
		end

	elseif net == "xhttp" or net == "splithttp" then
		o.transport.type = "xhttp"
		local opts = node["xhttp-opts"] or node["splithttp-opts"]
		if opts then
			o.transport.host = opts.host
			o.transport.path = opts.path
			o.transport.mode = opts.mode

			local extra = build_xhttp_extra(opts)

			-- download-settings
			if opts["download-settings"] then
				local d = opts["download-settings"]
				local effective = inherit(node, d)
				local ds = {
					address = domain_redir[effective.server] or effective.server,
					port = effective.port,
					network = "xhttp",
					security = effective.tls and "tls" or "none"
				}
				local sni = effective.servername or effective.sni or effective.server
				local alpn = build_alpn(effective.alpn)
				if effective.tls or effective["reality-opts"] then
					ds.tlsSettings = {
						serverName = sni,
						allowInsecure = effective["skip-cert-verify"] == true,
						fingerprint = effective["client-fingerprint"],
						pinnedPeerCertSha256 = effective.fingerprint and api.sha256_to_hex(effective.fingerprint) or nil,
						verifyPeerCertByName = effective["name-cert-verify"],
						alpn = alpn and api.split(alpn, ",") or nil,
						echConfigList = build_ech(effective)
					}
					local reality = effective["reality-opts"]
					if reality then
						ds.security = "reality"
						ds.realitySettings = {
							serverName = sni, fingerprint = effective["client-fingerprint"] or "chrome",
							publicKey = reality["public-key"], shortId = reality["short-id"] or ""
						}
						ds.tlsSettings = nil
					end
				end
				local xs = build_xhttp_extra(inherit(opts, d))
				xs.path = d.path or opts.path or "/"
				xs.host = d.host or opts.host or sni
				xs.mode = opts.mode or "auto"
				ds.xhttpSettings = xs

				extra.downloadSettings = ds
			end

			if next(extra) then
				o.transport.extra = json.stringify(extra)
			end
		end
	end

	return o
end

-- VLESS
local function encode_vless(node)
	local o = build_common(node)

	local link = "vless://" .. node.uuid .. "@" .. o.server .. ":" .. o.port
	local p = {}

	if type(node.flow) == "string" and node.flow:sub(1, 5) == "xtls-" then
		local fl = (node.flow == "xtls-rprx-vision-udp443") and "xtls-rprx-vision" or node.flow
		add_param(p, "flow", fl)
	end
	add_param(p, "encryption", node.encryption)

	-- TLS
	add_param(p, "security", o.tls.security or ((node.encryption and node.encryption ~= "" and node.encryption ~= "none") and "none" or nil))
	add_param(p, "pbk", o.tls.pbk)
	add_param(p, "sid", o.tls.sid)
	add_param(p, "spx", o.tls.spx)
	add_param(p, "pqv", o.tls.pqv)
	add_param(p, "rpq", o.tls.rpq)
	add_param(p, "sni", o.tls.sni)
	add_param(p, "fp", o.tls.fp)
	add_param(p, "alpn", o.tls.alpn)
	add_param(p, "ech", o.tls.ech)
	add_param(p, "pcs", o.tls.pcs)
	add_param(p, "spki", o.tls.spki)
	add_param(p, "vcn", o.tls.vcn)
	add_param(p, "allowInsecure", o.tls.insecure)

	-- transport
	add_param(p, "type", o.transport.type)
	add_param(p, "headerType", o.transport.headerType)
	add_param(p, "host", o.transport.host)
	add_param(p, "path", o.transport.path)
	add_param(p, "serviceName", o.transport.serviceName)
	add_param(p, "authority", o.transport.authority)
	add_param(p, "seed", o.transport.seed)
	add_param(p, "kcp_mtu", o.transport.kcp_mtu)
	add_param(p, "kcp_tti", o.transport.kcp_tti)
	add_param(p, "kcp_up", o.transport.kcp_up)
	add_param(p, "kcp_down", o.transport.kcp_down)
	add_param(p, "kcp_cong", o.transport.kcp_cong)
	add_param(p, "kcp_rbuf", o.transport.kcp_rbuf)
	add_param(p, "kcp_wbuf", o.transport.kcp_wbuf)
	add_param(p, "quicSecurity", o.transport.quicSecurity)
	add_param(p, "key", o.transport.key)
	add_param(p, "mode", o.transport.mode)
	add_param(p, "extra", o.transport.extra)
	if node.tfo then add_param(p, "tfo", true) end

	if #p > 0 then
		link = link .. "?" .. table.concat(p, "&")
	end

	return 0, link .. "#" .. urlencode(o.name or "")
end

-- Trojan
local function encode_trojan(node)
	local o = build_common(node)

	local link = "trojan://" .. urlencode(node.password) .. "@" .. o.server .. ":" .. o.port
	local p = {}

	add_param(p, "security", o.tls.security)
	add_param(p, "pbk", o.tls.pbk)
	add_param(p, "sid", o.tls.sid)
	add_param(p, "spx", o.tls.spx)
	add_param(p, "pqv", o.tls.pqv)
	add_param(p, "rpq", o.tls.rpq)
	add_param(p, "sni", o.tls.sni)
	add_param(p, "fp", o.tls.fp)
	add_param(p, "alpn", o.tls.alpn)
	add_param(p, "ech", o.tls.ech)
	add_param(p, "pcs", o.tls.pcs)
	add_param(p, "spki", o.tls.spki)
	add_param(p, "vcn", o.tls.vcn)
	add_param(p, "allowInsecure", o.tls.insecure)
	add_param(p, "type", o.transport.type)
	add_param(p, "headerType", o.transport.headerType)
	add_param(p, "host", o.transport.host)
	add_param(p, "path", o.transport.path)
	add_param(p, "serviceName", o.transport.serviceName)
	add_param(p, "authority", o.transport.authority)
	add_param(p, "seed", o.transport.seed)
	add_param(p, "kcp_mtu", o.transport.kcp_mtu)
	add_param(p, "kcp_tti", o.transport.kcp_tti)
	add_param(p, "kcp_up", o.transport.kcp_up)
	add_param(p, "kcp_down", o.transport.kcp_down)
	add_param(p, "kcp_cong", o.transport.kcp_cong)
	add_param(p, "kcp_rbuf", o.transport.kcp_rbuf)
	add_param(p, "kcp_wbuf", o.transport.kcp_wbuf)
	add_param(p, "quicSecurity", o.transport.quicSecurity)
	add_param(p, "key", o.transport.key)
	add_param(p, "mode", o.transport.mode)
	add_param(p, "extra", o.transport.extra)
	if node.tfo then add_param(p, "tfo", true) end

	if #p > 0 then
		link = link .. "?" .. table.concat(p, "&")
	end

	return 0, link .. "#" .. urlencode(o.name or "")
end

-- VMess
local function encode_vmess(node)
	local o = build_common(node)

	local obj = {
		v = "2",
		ps = o.name,
		add = node.server,
		port = tostring(node.port),
		id = node.uuid,
		aid = tostring(node.alterId or 0),
		net = o.transport.type,
		security = node.cipher,
		scy = node.cipher,
		type = o.transport.headerType or "none",
		host = o.transport.host or "",
		path = o.transport.path or "",
		tls = o.tls.security == "tls" and "tls" or "",
		sni = o.tls.sni,
		alpn = o.tls.alpn,
		fp = o.tls.fp,
		ech = o.tls.ech,
		pcs = o.tls.pcs,
		vcn = o.tls.vcn,
		insecure = o.tls.insecure and "1" or "0",
		tfo = node.tfo and "1" or "0",
		spki = o.tls.spki,
		seed = o.transport.seed,
		kcp_mtu = o.transport.kcp_mtu,
		kcp_tti = o.transport.kcp_tti,
		kcp_up = o.transport.kcp_up,
		kcp_down = o.transport.kcp_down,
		kcp_cong = o.transport.kcp_cong,
		kcp_rbuf = o.transport.kcp_rbuf,
		kcp_wbuf = o.transport.kcp_wbuf,
		quicSecurity = o.transport.quicSecurity,
		key = o.transport.key,
		mode = o.transport.mode,
		extra = o.transport.extra,
		detour = node["dialer-proxy"],
		iface = node["interface-name"],
		no_udp = (node.udp == false) and "1" or nil,
	}

	if o.transport.type == "grpc" then
		obj.path = o.transport.serviceName or ""
	end

	return 0, "vmess://" .. base64(json.stringify(obj))
end

-- SS
local function encode_ss(node)
	local raw_c = tostring(node.cipher or ""):lower()
	if raw_c == "plain" then raw_c = "none"
	elseif raw_c == "chacha20-poly1305" then raw_c = "chacha20-ietf-poly1305"
	elseif raw_c == "xchacha20-poly1305" then raw_c = "xchacha20-ietf-poly1305"
	end
	node.cipher = raw_c
	local ss_method = {
		["none"]=1, ["aes-128-gcm"]=1, ["aes-192-gcm"]=1, ["aes-256-gcm"]=1, ["chacha20-ietf-poly1305"]=1, ["xchacha20-ietf-poly1305"]=1, ["2022-blake3-aes-128-gcm"]=1, ["2022-blake3-aes-256-gcm"]=1, ["2022-blake3-chacha20-poly1305"]=1,
		["aes-128-ctr"]=1, ["aes-192-ctr"]=1, ["aes-256-ctr"]=1, ["aes-128-cfb"]=1, ["aes-192-cfb"]=1, ["aes-256-cfb"]=1, ["rc4-md5"]=1, ["chacha20-ietf"]=1, ["xchacha20"]=1,
	}
	if not ss_method[node.cipher or ""] then
		return 1, "订阅转换 → 丢弃 SS 节点：" .. (node.name or "") .. "，加密算法 '" .. tostring(node.cipher or "empty") .. "' 已被现代内核弃用（建议改用 aes-128-gcm / chacha20-ietf-poly1305 / 2022-blake3 系列）"
	end

	local userinfo = node.cipher .. ":" .. node.password
	local base = userinfo .. "@" .. host_format(node.server) .. ":" .. node.port
	local link = "ss://" .. base64(base)

	local p = {}

	if node.udp then add_param(p, "udp", true) end
	if node["udp-over-tcp"] then add_param(p, "uot", true) end

	if node.plugin then
		local plugin = (node.plugin == "obfs") and "obfs-local" or node.plugin
		if plugin == "shadow-tls" then
			local shadow_tls = base64(json.stringify(node["plugin-opts"] or {}))
			add_param(p, "shadow-tls", shadow_tls)
		elseif (plugin == "obfs-local" or plugin == "v2ray-plugin") and type(node._raw_sip003_opts) == "string" then
			add_param(p, "plugin", plugin .. ";" .. node._raw_sip003_opts)
		elseif plugin == "obfs-local" or plugin == "v2ray-plugin" then
			local opts = {}
			for k, v in pairs(node["plugin-opts"] or {}) do
				if plugin == "obfs-local" then
					if k == "mode" then k = "obfs" end
					if k == "host" then k = "obfs-host" end
				elseif plugin == "v2ray-plugin" then
					if k == "mode" and v == "websocket" then
						v = nil
					elseif type(v) == "boolean" then
						if v == true then
							table.insert(opts, k)
						end
						v = nil
					end
				end
				if v ~= nil then
					if type(v) == "boolean" then
						v = v and "1" or "0"
					end
					table.insert(opts, k .. "=" .. v)
				end
			end
			if #opts > 0 then plugin = plugin .. ";" .. table.concat(opts, ";") end
			add_param(p, "plugin", plugin)
		else
			return 1, "订阅转换 → 丢弃 SS 节点：" .. (node.name or "") .. "，因 Core 不支持 " .. plugin .. " 插件"
		end
	elseif node.network and node.network ~= "" then
		local o = build_common(node)
		add_param(p, "type", o.transport.type)
		add_param(p, "headerType", o.transport.headerType)
		add_param(p, "host", o.transport.host)
		add_param(p, "path", o.transport.path)
		add_param(p, "serviceName", o.transport.serviceName)
		add_param(p, "authority", o.transport.authority)
		add_param(p, "seed", o.transport.seed)
		add_param(p, "kcp_mtu", o.transport.kcp_mtu)
		add_param(p, "kcp_tti", o.transport.kcp_tti)
		add_param(p, "kcp_up", o.transport.kcp_up)
		add_param(p, "kcp_down", o.transport.kcp_down)
		add_param(p, "kcp_cong", o.transport.kcp_cong)
		add_param(p, "kcp_rbuf", o.transport.kcp_rbuf)
		add_param(p, "kcp_wbuf", o.transport.kcp_wbuf)
		add_param(p, "quicSecurity", o.transport.quicSecurity)
		add_param(p, "key", o.transport.key)
		add_param(p, "mode", o.transport.mode)
		add_param(p, "extra", o.transport.extra)
		add_param(p, "security", o.tls.security)
		add_param(p, "pbk", o.tls.pbk)
		add_param(p, "sid", o.tls.sid)
		add_param(p, "spx", o.tls.spx)
		add_param(p, "pqv", o.tls.pqv)
	add_param(p, "rpq", o.tls.rpq)
		add_param(p, "sni", o.tls.sni)
		add_param(p, "fp", o.tls.fp)
		add_param(p, "alpn", o.tls.alpn)
		add_param(p, "ech", o.tls.ech)
		add_param(p, "pcs", o.tls.pcs)
		add_param(p, "spki", o.tls.spki)
		add_param(p, "vcn", o.tls.vcn)
		add_param(p, "allowInsecure", o.tls.insecure)
		if node.tfo then add_param(p, "tfo", true) end
	end

	if #p > 0 then
		link = link .. "?" .. table.concat(p, "&")
	end

	return 0, link .. "#" .. urlencode(node.name or "")
end

-- Hysteria
local function encode_hysteria(node)
	if node.protocol and node.protocol ~= "udp" then
		return 1, "订阅转换 → 丢弃 Hysteria 节点：" .. node.name .. "，当前 Core 不支持 " .. node.protocol .. " 传输"
	end
	local link = "hysteria://" .. host_format(node.server) .. ":" .. (node.port or "")
	local p = {}

	add_param(p, "auth", node["auth-str"])
	add_param(p, "mport", node.ports)
	add_param(p, "obfsParam", node.obfs)
	add_param(p, "sni", node.sni)
	add_param(p, "upmbps", bandwidth_mbps(node.up))
	add_param(p, "downmbps", bandwidth_mbps(node.down))
	add_param(p, "insecure", node["skip-cert-verify"] == true)
	add_param(p, "vcn", node["name-cert-verify"])
	add_param(p, "pinSHA256", node.fingerprint)

	add_param(p, "alpn", build_alpn(node.alpn))

	if #p > 0 then
		link = link .. "?" .. table.concat(p, "&")
	end

	return 0, link .. "#" .. urlencode(node.name or "")
end

-- Hysteria2
local function encode_hysteria2(node)
	-- Hopping subscriptions may omit port; keep a valid fallback for all cores.
	local port = node.port or tostring(node.ports or ""):match("^%s*(%d+)")
	local link = "hysteria2://" .. urlencode(node.password or "") .. "@" .. host_format(node.server) .. ":" .. port
	local p = {}

	add_param(p, "mport", node.ports)
	add_param(p, "hopInterval", node["hop-interval"])
	add_param(p, "obfs", node.obfs)
	add_param(p, "obfs-password", node["obfs-password"])
	add_param(p, "minPacketSize", node["obfs-min-packet-size"])
	add_param(p, "maxPacketSize", node["obfs-max-packet-size"])
	add_param(p, "upmbps", bandwidth_mbps(node.up))
	add_param(p, "downmbps", bandwidth_mbps(node.down))
	add_param(p, "ech", build_ech(node))
	add_param(p, "vcn", node["name-cert-verify"])
	add_param(p, "sni", node.sni)
	add_param(p, "insecure", node["skip-cert-verify"] == true)
	add_param(p, "pinSHA256", node.fingerprint)
	add_param(p, "spki", node["spki-fingerprint"])
	add_param(p, "bbr_profile", node["bbr-profile"])
	if node["disable-chrome-parrot"] then add_param(p, "disable_chrome_parrot", "1") end

	if #p > 0 then
		link = link .. "?" .. table.concat(p, "&")
	end

	return 0, link .. "#" .. urlencode(node.name or "")
end

-- TUIC
local function encode_tuic(node)
	if node.token then
		return 1, "订阅转换 → 丢弃 TUIC 节点：" .. node.name .. "，当前 Core 不支持 TUIC v4"
	end
	if not node.uuid or node.password == nil then
		return 1, "订阅转换 → 丢弃 TUIC 节点：" .. node.name .. "，认证信息不完整。"
	end
	local link = "tuic://" .. urlencode(node.uuid) .. ":" .. urlencode(node.password) .. "@" .. host_format(node.server) .. ":" .. node.port
	local p = {}

	add_param(p, "congestion_control", node["congestion-controller"])
	add_param(p, "alpn", build_alpn(node.alpn))
	add_param(p, "sni", node.sni)
	if node["disable-sni"] then add_param(p, "disable_sni", true) end
	add_param(p, "allowInsecure", node["skip-cert-verify"] == true)
	add_param(p, "udp_relay_mode", node["udp-relay-mode"])
	add_param(p, "pcs", node.fingerprint)
	add_param(p, "spki", node["spki-fingerprint"])
	add_param(p, "vcn", node["name-cert-verify"])

	if #p > 0 then
		link = link .. "?" .. table.concat(p, "&")
	end

	return 0, link .. "#" .. urlencode(node.name or "")
end

-- AnyTLS
local function encode_anytls(node)
	local err_msg
	if node["shadow-tls-opts"] then
		err_msg = "ShadowTLS"
	elseif node["restls-opts"] then
		err_msg = "ResTLS"
	elseif node["jls-opts"] then
		err_msg = "JLS"
	end
	if err_msg then
		err_msg = "订阅转换 → 丢弃 AnyTLS 节点：" .. (node.name or "") .. "，因 Sing-Box 不支持 AnyTLS + " .. err_msg
		return 1, err_msg
	end

	local o = build_common(node)

	local link = "anytls://" .. urlencode(node.password or "") .. "@" .. host_format(node.server) .. ":" .. node.port
	local p = {}

	add_param(p, "security", o.tls.security)
	add_param(p, "pbk", o.tls.pbk)
	add_param(p, "sid", o.tls.sid)
	add_param(p, "spx", o.tls.spx)
	add_param(p, "pqv", o.tls.pqv)
	add_param(p, "rpq", o.tls.rpq)
	add_param(p, "sni", o.tls.sni)
	add_param(p, "alpn", o.tls.alpn)
	add_param(p, "fp", o.tls.fp)
	add_param(p, "ech", o.tls.ech)
	add_param(p, "pcs", o.tls.pcs)
	add_param(p, "spki", o.tls.spki)
	add_param(p, "vcn", o.tls.vcn)
	add_param(p, "insecure", o.tls.insecure)

	if #p > 0 then
		link = link .. "?" .. table.concat(p, "&")
	end

	return 0, link .. "#" .. urlencode(node.name or "")
end

-- snell
local function encode_snell(node)
	local err_msg
	local obfs = node["obfs-opts"] or {}
	if obfs.mode and obfs.mode ~= "http" and obfs.mode ~= "tls" and obfs.mode ~= "none" then
		err_msg = obfs.mode
	end
	if err_msg then
		err_msg = "订阅转换 → 丢弃 Snell 节点：" .. (node.name or "") .. "，因 Sing-Box 不支持 Snell + " .. err_msg
		return 1, err_msg
	end
	local version = node.version and tonumber(node.version) or 4
	version = (version == 5) and 4 or version
	if version < 4 then
		err_msg = "订阅转换 → 丢弃 Snell 节点：" .. (node.name or "") .. "，因 Sing-Box 不支持 Snell 版本小于 4"
		return 1, err_msg
	end

	local link = "snell://" .. host_format(node.server) .. ":" .. node.port
	local p = {}

	add_param(p, "psk", node.psk)
	add_param(p, "userkey", node.userkey)
	add_param(p, "mode", node.mode)
	add_param(p, "version", version)
	if obfs.mode == "http" then
		add_param(p, "obfs", "http")
		add_param(p, "obfs-host", obfs.host)
	end
	add_param(p, "reuse", node.reuse and "1" or "0")

	if #p > 0 then
		link = link .. "?" .. table.concat(p, "&")
	end

	return 0, link .. "#" .. urlencode(node.name or "")
end

local function build_local_address(node)
	local addresses = {}
	for _, field in ipairs({ "ip", "ipv6" }) do
		local value = node[field]
		if value and value ~= "" then
			addresses[#addresses + 1] = value:find("/", 1, true) and value or value .. (field == "ip" and "/32" or "/128")
		end
	end
	return table.concat(addresses, ",")
end

-- WireGuard / AmneziaWG
local function encode_wireguard(node)
	local amz = type(node["amnezia-wg-option"]) == "table" and node["amnezia-wg-option"] or nil
	if amz and not api.is_singbox_extended() then
		return 1, "订阅转换 → 丢弃 WireGuard 节点：" .. node.name .. "，当前 Core 不支持 AmneziaWG。"
	end
	local link = "wireguard://" .. urlencode(node["private-key"] or "") .. "@" .. host_format(node.server) .. ":" .. node.port
	local p = {}

	add_param(p, "publickey", node["public-key"])
	add_param(p, "presharedkey", node["pre-shared-key"])
	add_param(p, "address", build_local_address(node))
	add_param(p, "reserved", type(node.reserved) == "table" and table.concat(node.reserved, ",") or node.reserved)
	add_param(p, "mtu", tonumber(node.mtu) ~= 0 and node.mtu or 1408)
	add_param(p, "persistent-keepalive", node["persistent-keepalive"])
	if amz then
		add_param(p, "awg", "1")
		for _, k in ipairs({ "jc", "jmin", "jmax", "s1", "s2", "s3", "s4", "h1", "h2", "h3", "h4", "i1", "i2", "i3", "i4", "i5" }) do
			if amz[k] ~= nil and tostring(amz[k]) ~= "" then
				add_param(p, k, tostring(amz[k]))
			end
		end
	end

	if #p > 0 then
		link = link .. "?" .. table.concat(p, "&")
	end

	return 0, link .. "#" .. urlencode(node.name or "")
end

-- WARP
local function encode_warp(node)
	if not api.is_singbox_extended() then
		return 1, "订阅转换 → 丢弃 WARP 节点：" .. tostring(node.name) .. "，需要 sing-box-extended 核心。"
	end
	local srv = (node.server and node.server ~= "") and host_format(node.server) or "auto"
	local prt_n = tonumber(node.port)
	local prt = (prt_n and prt_n > 0) and prt_n or 2408
	local auth = urlencode(node["private-key"] or "")
	local link = "warp://" .. (auth ~= "" and (auth .. "@") or "") .. srv .. ((srv ~= "auto" and prt_n and prt_n > 0) and (":" .. tostring(prt)) or "")
	local p = {}
	add_param(p, "license", node.license or node["license-key"])
	add_param(p, "id", node.id)
	add_param(p, "auth_token", node["auth-token"] or node.auth_token)
	add_param(p, "keepalive", node["persistent-keepalive"])
	local amz = type(node["amnezia-wg-option"]) == "table" and node["amnezia-wg-option"] or nil
	if amz then
		add_param(p, "awg", "1")
		for _, k in ipairs({ "jc", "jmin", "jmax", "i1", "i2", "i3", "i4", "i5" }) do
			if amz[k] ~= nil and tostring(amz[k]) ~= "" then add_param(p, k, tostring(amz[k])) end
		end
	end
	if #p > 0 then link = link .. "?" .. table.concat(p, "&") end
	return 0, link .. "#" .. urlencode(node.name or "WARP")
end

-- MASQUE
local function encode_masque(node)
	if node.network == "h3-l4proxy" and not api.is_singbox_extended() then
		return 1, "订阅转换 → 丢弃 MASQUE 节点：" .. node.name .. "，当前 Core 不支持 h3-l4proxy 传输。"
	end
	local srv = (node.server and node.server ~= "") and host_format(node.server) or "auto"
	local prt_n = tonumber(node.port)
	local prt = (srv ~= "auto") and ((prt_n and prt_n > 0) and (":" .. tostring(prt_n)) or ":443") or ""
	local pk = node["private-key"] or ""
	local link = "masque://" .. (pk ~= "" and (urlencode(pk) .. "@") or "") .. srv .. prt
	local p = {}

	add_param(p, "publickey", node["public-key"])
	add_param(p, "license", node.license or node["license-key"])
	add_param(p, "id", node.id)
	add_param(p, "auth_token", node["auth-token"] or node.auth_token)
	add_param(p, "address", build_local_address(node))
	add_param(p, "network", node.network)
	add_param(p, "alpn", node.network == "h2" and "h2" or "h3")
	add_param(p, "sni", (node.sni and node.sni ~= "") and node.sni or nil)
	add_param(p, "path", node.uri and node.uri:match("^https?://[^/]+(/.*)$"))

	if #p > 0 then
		link = link .. "?" .. table.concat(p, "&")
	end

	return 0, link .. "#" .. urlencode(node.name or "")
end

-- Mieru
local function encode_mieru(node)
	if not api.singbox_has_mieru() then
		return 1, "订阅转换 → 丢弃 Mieru 节点：" .. tostring(node.name) .. "，当前核心未包含 with_mieru。"
	end
	local prange = node["port-range"] or node.ports
	if type(prange) == "table" then prange = table.concat(prange, ",") end
	local port = node.port or tostring(prange or ""):match("^%s*(%d+)") or "443"
	local link = "mieru://" .. urlencode(node.username or "") .. ":" .. urlencode(node.password or "") .. "@" .. host_format(node.server) .. ":" .. tostring(port)
	local p = {}
	add_param(p, "transport", (node.transport or "TCP"):upper())
	add_param(p, "port-range", prange)
	add_param(p, "multiplexing", node.multiplexing)
	add_param(p, "handshake-mode", node["handshake-mode"] or node.handshake_mode)
	add_param(p, "mtu", node.mtu)
	if #p > 0 then link = link .. "?" .. table.concat(p, "&") end
	return 0, link .. "#" .. urlencode(node.name or "")
end

-- Sudoku
local function encode_sudoku(node)
	if not (api.is_singbox_extended() and (api.get_singbox_tags() or ""):find("with_sudoku", 1, true)) then
		return 1, "订阅转换 → 丢弃 Sudoku 节点：" .. tostring(node.name) .. "，当前核心未启用 with_sudoku。"
	end
	local link = "sudoku://" .. urlencode(node.key or node.password or "") .. "@" .. host_format(node.server) .. ":" .. tostring(node.port)
	local p = {}
	add_param(p, "aead", node["aead-method"] or node.aead_method)
	add_param(p, "table_type", node["table-type"] or node.table_type)
	add_param(p, "padding_min", node["padding-min"] or node.padding_min)
	add_param(p, "padding_max", node["padding-max"] or node.padding_max)
	add_param(p, "custom_table", node["custom-table"] or node.custom_table)
	add_param(p, "multiplex", node.multiplex)
	if node["http-mask"] ~= nil then
		add_param(p, "http_mask", node["http-mask"] and "1" or "0")
	end
	add_param(p, "mode", node["http-mask-mode"])
	add_param(p, "host", node["http-mask-host"])
	add_param(p, "path_root", node["path-root"])
	if node.tls then
		add_param(p, "tls", "1")
		add_param(p, "sni", node.sni or node.servername)
		add_param(p, "insecure", node["skip-cert-verify"] == true)
	end
	if #p > 0 then link = link .. "?" .. table.concat(p, "&") end
	return 0, link .. "#" .. urlencode(node.name or "")
end

-- TrustTunnel
local function encode_trusttunnel(node)
	if not (api.is_singbox_extended() and (api.get_singbox_tags() or ""):find("with_trusttunnel", 1, true)) then
		return 1, "订阅转换 → 丢弃 TrustTunnel 节点：" .. tostring(node.name) .. "，当前核心未启用 with_trusttunnel。"
	end
	local link = "trusttunnel://" .. urlencode(node.username or "") .. ":" .. urlencode(node.password or "") .. "@" .. host_format(node.server) .. ":" .. tostring(node.port)
	local p = {}
	if node.quic then add_param(p, "quic", "1") end
	if node["health-check"] ~= nil then add_param(p, "health_check", node["health-check"] and "1" or "0") end
	add_param(p, "congestion", node["congestion-controller"])
	add_param(p, "sni", node.sni or node.servername)
	if node["disable-sni"] then add_param(p, "disable_sni", "1") end
	add_param(p, "insecure", node["skip-cert-verify"] == true)
	add_param(p, "alpn", build_alpn(node.alpn))
	add_param(p, "fp", node["client-fingerprint"])
	add_param(p, "spki", node["spki-fingerprint"])
	add_param(p, "ech", build_ech(node))
	if #p > 0 then link = link .. "?" .. table.concat(p, "&") end
	return 0, link .. "#" .. urlencode(node.name or "")
end

local function encode_node(node)
	if type(node) ~= "table" or not node.type or not node.name then
		return 1, "订阅转换 → 跳过格式不完整的节点。"
	end
	node = inherit(node)
	if node.type == "wireguard" and node.peers and #node.peers > 0 then
		local peer = node.peers[1]
		node.server, node.port = peer.server, peer.port
		node["public-key"], node["pre-shared-key"], node.reserved = peer["public-key"], peer["pre-shared-key"], peer.reserved
	end
	local allow_empty_ep = (node.type == "warp" or (node.type == "masque" and api.is_singbox_extended()))
	local has_port = node.port or ((node.type == "hysteria2" or node.type == "mieru") and (node.ports or node["port-range"]))
	if not allow_empty_ep and (not node.server or node.server == "" or not has_port) then
		return 1, "订阅转换 → 丢弃节点：" .. tostring(node.name) .. "，节点信息不完整。"
	end

	local t = node.type
	if t == "hysteria" or t == "hysteria2" then
		local up, down = bandwidth_mbps(node.up), bandwidth_mbps(node.down)
		if (node.up ~= nil and up == nil) or (node.down ~= nil and down == nil) then
			return 1, "订阅转换 → 丢弃节点：" .. tostring(node.name) .. "，带宽格式不正确。"
		end
		node.up, node.down = up, down
	end

	node.server = domain_redir[node.server] or node.server

	local function encode_socks_or_http(n, is_http)
		local scheme = is_http and ((n.tls == true) and "https" or "http") or "socks5"
		local auth = ""
		if n.username and tostring(n.username) ~= "" then
			auth = urlencode(n.username) .. ":" .. urlencode(n.password or "") .. "@"
		end
		local link = scheme .. "://" .. auth .. host_format(n.server) .. ":" .. tostring(n.port)
		local p = {}
		if n["udp-over-tcp"] or n.uot then add_param(p, "uot", true) end
		if n.tfo then add_param(p, "tfo", true) end
		if n.tls then
			add_param(p, "sni", n.servername or n.sni)
			add_param(p, "alpn", build_alpn(n.alpn))
			add_param(p, "fp", n["client-fingerprint"])
			add_param(p, "ech", build_ech(n))
			add_param(p, "pcs", n.fingerprint)
			add_param(p, "spki", n["spki-fingerprint"])
			add_param(p, "vcn", n["name-cert-verify"])
			add_param(p, "allowInsecure", n["skip-cert-verify"] == true)
		end
		if #p > 0 then link = link .. "?" .. table.concat(p, "&") end
		return 0, link .. "#" .. urlencode(n.name or "")
	end

	local rc, res
	if t == "vless" then rc, res = encode_vless(node)
	elseif t == "trojan" then rc, res = encode_trojan(node)
	elseif t == "vmess" then rc, res = encode_vmess(node)
	elseif t == "ss" or t == "shadowsocks" then rc, res = encode_ss(node)
	elseif t == "socks5" or t == "socks" then rc, res = encode_socks_or_http(node, false)
	elseif t == "http" or t == "https" then
		if t == "https" then node.tls = true end
		rc, res = encode_socks_or_http(node, true)
	elseif t == "hysteria" then rc, res = encode_hysteria(node)
	elseif t == "hysteria2" then rc, res = encode_hysteria2(node)
	elseif t == "tuic" then rc, res = encode_tuic(node)
	elseif t == "anytls" then rc, res = encode_anytls(node)
	elseif t == "snell" then rc, res = encode_snell(node)
	elseif t == "wireguard" then rc, res = encode_wireguard(node)
	elseif t == "warp" then rc, res = encode_warp(node)
	elseif t == "masque" then rc, res = encode_masque(node)
	elseif t == "mieru" then rc, res = encode_mieru(node)
	elseif t == "sudoku" then rc, res = encode_sudoku(node)
	elseif t == "trusttunnel" then rc, res = encode_trusttunnel(node)
	else
		api.log("订阅转换 → 丢弃不支持的节点：" .. node.name .. "，节点类型：" .. t)
		return
	end
	if rc == 0 and type(res) == "string" and t ~= "vmess" then
		local dp = node["dialer-proxy"]
		local ifc = node["interface-name"]
		local extra_q = {}
		if type(dp) == "string" and dp ~= "" and dp ~= "direct" and dp ~= "freedom" then
			extra_q[#extra_q + 1] = "detour=" .. urlencode(dp)
		end
		if type(ifc) == "string" and ifc ~= "" then
			extra_q[#extra_q + 1] = "iface=" .. urlencode(ifc)
		end
		if node.udp == false then
			extra_q[#extra_q + 1] = "no_udp=1"
		end
		if #extra_q > 0 then
			local pre, frag = res:match("^(.-)#(.*)$")
			pre = pre or res
			local sep = pre:find("?", 1, true) and "&" or "?"
			res = pre .. sep .. table.concat(extra_q, "&") .. (frag and ("#" .. frag) or "")
		end
	end
	return rc, res
end

local function parse_dns_endpoint(value)
	if type(value) ~= "string" then return nil end
	value = api.trim(value)
	-- Clash fragments and URL queries cannot be preserved by both node DNS backends.
	if value == "" or value:find("[%s#?@,]") then return nil end
	local url = value:find("://", 1, true) and value or "udp://" .. value
	local ok, endpoint = pcall(api.parseURL, url)
	if not ok or not endpoint then return nil end
	local protocol = endpoint.protocol
	if protocol ~= "udp" and protocol ~= "tcp" and protocol ~= "https" then return nil end
	local host = endpoint.hostname
	if not host or not (api.is_ip(host) or api.datatypes.hostname(host)) then return nil end
	local bracketed = endpoint.host:sub(1, 1) == "["
	local ipv6 = api.datatypes.ip6addr(host)
	if bracketed and not ipv6 then return nil end
	if protocol == "https" and ipv6 and not bracketed then return nil end
	local port = endpoint.port or (protocol == "https" and 443 or 53)
	if port < 1 or port > 65535 then return nil end
	if protocol ~= "https" and endpoint.pathname then return nil end
	return { protocol = protocol, host = host:lower():gsub("%.$", ""), port = port, url = url }
end

local function is_loopback_dns(host)
	return host == "localhost" or (api.datatypes.ip4addr(host) and host:match("^127%.")) or host:match("^[0:]+:0*1$")
end

local function is_unspecified_dns(host)
	return host == "0.0.0.0" or host:match("^[0:]+$")
end

-- Generic public DNS resolvers (NextBox subdns parity): never treat boilerplate public DNS in a subscription
-- as an airport-exclusive node domain resolver, keeping user's global Direct DNS clean.
local PUBLIC_DNS_HOSTS = {
	["8.8.8.8"] = true, ["8.8.4.4"] = true, ["1.1.1.1"] = true, ["1.0.0.1"] = true,
	["9.9.9.9"] = true, ["149.112.112.112"] = true, ["208.67.222.222"] = true, ["208.67.220.220"] = true,
	["94.140.14.14"] = true, ["94.140.15.15"] = true, ["185.222.222.222"] = true,
	["223.5.5.5"] = true, ["223.6.6.6"] = true, ["119.29.29.29"] = true, ["119.28.28.28"] = true,
	["180.76.76.76"] = true, ["114.114.114.114"] = true, ["114.114.115.115"] = true,
	["1.2.4.8"] = true, ["210.2.4.8"] = true, ["101.226.4.6"] = true,
	["2001:4860:4860::8888"] = true, ["2001:4860:4860::8844"] = true,
	["2606:4700:4700::1111"] = true, ["2606:4700:4700::1001"] = true,
	["dns.google"] = true, ["dns.google.com"] = true, ["cloudflare-dns.com"] = true,
	["one.one.one.one"] = true, ["1dot1dot1dot1.cloudflare-dns.com"] = true,
	["security.cloudflare-dns.com"] = true, ["dns.quad9.net"] = true,
	["dns.adguard.com"] = true, ["dns.adguard-dns.com"] = true, ["doh.opendns.com"] = true,
	["dns.alidns.com"] = true, ["doh.pub"] = true, ["dot.pub"] = true, ["dns.pub"] = true,
	["doh.360.cn"] = true, ["dot.360.cn"] = true, ["dns.twnic.tw"] = true,
	["dns.nextdns.io"] = true, ["doh.dns.sb"] = true, ["dns.sb"] = true,
}

local function is_public_dns_host(host)
	if not host or host == "" then return false end
	return PUBLIC_DNS_HOSTS[host:lower():gsub("%.$", "")] == true
end

local function extract_clash_dns(data, nodes)
	local dns = data.dns
	if type(dns) ~= "table" or not dns["proxy-server-nameserver"] then return nil end
	local nameservers = dns["proxy-server-nameserver"]
	if (type(nameservers) ~= "table" or #nameservers == 0) and (type(nameservers) ~= "string" or api.trim(nameservers) == "") then return nil end
	local listener = parse_dns_endpoint(dns.listen)
	local resolving = {}
	local policy = dns["nameserver-policy"]
	local has_policy = type(policy) == "table" and next(policy)
	local function pick(candidates, depth, allow_public)
		if depth > 4 then return nil end
		if type(candidates) == "string" then candidates = { candidates } end
		if type(candidates) ~= "table" then return nil end
		for _, value in ipairs(candidates) do
			local endpoint = parse_dns_endpoint(value)
			if endpoint and not is_unspecified_dns(endpoint.host) and (allow_public or not is_public_dns_host(endpoint.host)) then
				if is_loopback_dns(endpoint.host) then
					local key = endpoint.protocol .. "://" .. endpoint.host .. ":" .. endpoint.port
					local listen_matches = listener and listener.protocol ~= "https" and listener.port == endpoint.port and (
						listener.host == endpoint.host or
						(listener.host == "0.0.0.0" and not endpoint.host:find(":", 1, true)) or
						(is_unspecified_dns(listener.host) and listener.host ~= "0.0.0.0" and endpoint.host:find(":", 1, true)) or
						(endpoint.host == "localhost" and is_loopback_dns(listener.host)))
					if endpoint.protocol ~= "https" and dns.enable == true and listen_matches and not resolving[key] and not has_policy then
						resolving[key] = true
						local resolver = pick(dns.nameserver, depth + 1, allow_public)
						resolving[key] = nil
						if resolver then return resolver end
					end
				elseif endpoint.protocol == "https" then
					return { domain_resolver = "https", domain_resolver_dns_https = endpoint.url }
				elseif api.datatypes.ip4addr(endpoint.host) then
					return { domain_resolver = endpoint.protocol, domain_resolver_dns = endpoint.host .. ":" .. endpoint.port }
				end
			end
		end
	end
	local logged = {}
	local function log_resolver(resolver)
		if not resolver then return end
		local address = resolver.domain_resolver_dns_https or resolver.domain_resolver .. "://" .. resolver.domain_resolver_dns
		if not logged[address] then
			api.log("    - 订阅转换 → 已提取节点域名 DNS：" .. address)
			logged[address] = true
		end
	end
	local resolver = pick(nameservers, 0)
	local node_policy = dns["proxy-server-nameserver-policy"]
	if node_policy ~= nil and type(node_policy) ~= "table" then return nil end
	if type(node_policy) == "table" and next(node_policy) then
		local exact, wildcard = {}, {}
		for pattern, candidates in pairs(node_policy) do
			if type(pattern) ~= "string" then return nil end
			pattern = api.trim(pattern):lower():gsub("%.$", "")
			local suffix = pattern:match("^%*%.(.+)$")
			local domain, rules = suffix or pattern, suffix and wildcard or exact
			-- 遇到不支持的规则集、geosite 等策略时跳过自动 DNS 提取。
			if not api.datatypes.hostname(domain) or domain:find("[*+:]") or rules[domain] then return nil end
			rules[domain] = { resolver = pick(candidates, 0, true) }
		end
		local node_resolvers = {}
		for _, node in ipairs(nodes) do
			local host = node.type == "wireguard" and node.peers and node.peers[1] and node.peers[1].server or node.server
			if type(host) == "string" then
				host = (domain_redir[host] or host):lower():gsub("%.$", "")
				if not api.is_ip(host) then
					-- 优先匹配完整域名，'*' 仅匹配一层子域名。
					local rule = exact[host] or wildcard[host:match("^[^.]+%.(.+)$")]
					local selected = resolver
					if rule then selected = rule.resolver end
					node_resolvers[host] = selected
					log_resolver(selected)
				end
			end
		end
		return next(node_resolvers) and { nodes = node_resolvers } or nil
	end
	log_resolver(resolver)
	return resolver
end

local function convert_singbox_outbound_to_clash(ob)
	if type(ob) ~= "table" or type(ob.type) ~= "string" then return nil end
	local t = ob.type:lower()
	local skip_types = {
		direct = true, block = true, dns = true, selector = true, urltest = true,
		fallback = true, failover = true, parser = true,
		["bandwidth-limiter"] = true, ["connection-limiter"] = true,
		["rate-limiter"] = true, ["traffic-limiter"] = true,
	}
	if skip_types[t] then return nil, true end
	local map_type = (t == "shadowsocks") and "ss" or ((t == "masque-client") and "masque" or t)
	local n = {
		type = map_type,
		name = tostring(ob.tag or (map_type .. "-" .. tostring(ob.server or ""))),
		server = ob.server,
		port = ob.server_port,
		ports = type(ob.server_ports) == "table" and table.concat(ob.server_ports, ",") or ob.server_ports,
		uuid = ob.uuid,
		password = ob.password,
		cipher = ob.method or ob.security,
		flow = ob.flow,
		up = ob.up_mbps or ob.up,
		down = ob.down_mbps or ob.down,
		["auth-str"] = ob.auth_str,
		["congestion-controller"] = ob.congestion_control or ob.congestion_controller,
		["udp-relay-mode"] = ob.udp_relay_mode,
		["bbr-profile"] = ob.bbr_profile,
		["disable-chrome-parrot"] = ob.disable_chrome_parrot == true or nil,
	}
	if ob.hop_interval then
		local hmin = tostring(ob.hop_interval):match("^(%d+)")
		local hmax = ob.hop_interval_max and tostring(ob.hop_interval_max):match("^(%d+)") or nil
		n["hop-interval"] = (hmin and hmax and hmax ~= hmin) and (hmin .. "-" .. hmax) or hmin
	end
	if type(ob.obfs) == "table" and ob.obfs.type then
		n.obfs = ob.obfs.type
		n["obfs-password"] = ob.obfs.password
		n["obfs-min-packet-size"] = ob.obfs.min_packet_size
		n["obfs-max-packet-size"] = ob.obfs.max_packet_size
	end
	if type(ob.tls) == "table" and ob.tls.enabled then
		n.tls = true
		n.servername = ob.tls.server_name
		n.sni = ob.tls.server_name
		n["disable-sni"] = ob.tls.disable_sni == true or nil
		n["skip-cert-verify"] = ob.tls.insecure == true
		n.alpn = ob.tls.alpn
		if ob.tls.certificate_public_key_sha256 then
			local spki = type(ob.tls.certificate_public_key_sha256) == "table" and ob.tls.certificate_public_key_sha256[1] or ob.tls.certificate_public_key_sha256
			n["spki-fingerprint"] = spki
		end
		if type(ob.tls.ech) == "table" and ob.tls.ech.enabled then
			n["ech-opts"] = {
				enable = true,
				config = type(ob.tls.ech.config) == "table" and table.concat(ob.tls.ech.config, "\n") or ob.tls.ech.config,
			}
		end
		if type(ob.tls.utls) == "table" and ob.tls.utls.enabled then
			n["client-fingerprint"] = ob.tls.utls.fingerprint
		end
		if type(ob.tls.reality) == "table" and ob.tls.reality.enabled then
			n["reality-opts"] = {
				["public-key"] = ob.tls.reality.public_key,
				["short-id"] = ob.tls.reality.short_id,
				["support-x25519mlkem768"] = ob.tls.reality.support_x25519mlkem768,
			}
		end
	end
	if type(ob.transport) == "table" and ob.transport.type then
		local tr = ob.transport
		n.network = tr.type
		if tr.type == "ws" then
			n["ws-opts"] = { path = tr.path, headers = tr.headers, ["max-early-data"] = tr.max_early_data, ["early-data-header-name"] = tr.early_data_header_name }
		elseif tr.type == "grpc" then
			n["grpc-opts"] = { ["grpc-service-name"] = tr.service_name }
		elseif tr.type == "http" then
			local host_v = type(tr.host) == "table" and tr.host[1] or tr.host
			n["h2-opts"] = { path = tr.path, host = host_v and { host_v } or nil }
		elseif tr.type == "httpupgrade" then
			n.network = "ws"
			n["ws-opts"] = { path = tr.path, headers = tr.headers, ["v2ray-http-upgrade"] = true }
		elseif tr.type == "xhttp" then
			local xraw = {}
			local has_xraw = false
			for xk, xv in pairs(tr) do
				if xk ~= "type" and xk ~= "path" and xk ~= "host" and xk ~= "mode" then
					xraw[xk] = xv
					has_xraw = true
				end
			end
			n["xhttp-opts"] = {
				path = tr.path,
				host = tr.host,
				mode = tr.mode,
				headers = tr.headers,
				raw_xray_extra = has_xraw and xraw or nil,
			}
		end
	end
	if map_type == "wireguard" then
		n["private-key"] = ob.private_key
		local wg_addrs = ob.address or ob.local_address
		if type(wg_addrs) == "table" then
			for _, wa in ipairs(wg_addrs) do
				local ws = tostring(wa or "")
				if ws:find(":", 1, true) then
					n.ipv6 = n.ipv6 or ws
				else
					n.ip = n.ip or ws
				end
			end
		elseif type(wg_addrs) == "string" then
			if wg_addrs:find(":", 1, true) then n.ipv6 = wg_addrs else n.ip = wg_addrs end
		end
		n.mtu = ob.mtu
		n.reserved = ob.reserved
		if type(ob.peers) == "table" and ob.peers[1] then
			local pr = ob.peers[1]
			n.server = pr.server or pr.address or n.server
			n.port = pr.server_port or pr.port or n.port
			n["public-key"] = pr.public_key
			n["pre-shared-key"] = pr.pre_shared_key
			n.reserved = pr.reserved or n.reserved
		else
			n["public-key"] = ob.peer_public_key
			n["pre-shared-key"] = ob.pre_shared_key
		end
		if type(ob.amnezia) == "table" then
			n["amnezia-wg-option"] = ob.amnezia
		end
	elseif map_type == "warp" then
		n.server = ob.address or ob.server
		n.port = ob.port or ob.server_port
		n["persistent-keepalive"] = ob.persistent_keepalive_interval
		if type(ob.profile) == "table" then
			n["private-key"] = ob.profile.private_key
			n.license = ob.profile.license_key
			n.id = ob.profile.id
			n["auth-token"] = ob.profile.auth_token
		end
		if type(ob.amnezia) == "table" then
			n["amnezia-wg-option"] = ob.amnezia
		end
	elseif map_type == "masque" then
		n.server = ob.address or ob.server
		n.port = ob.port or ob.server_port
		n.network = ob.use_l4_proxy and "h3-l4proxy" or (ob.use_http2 and "h2" or "h3")
		if type(ob.profile) == "table" then
			n["private-key"] = ob.profile.private_key
			n.license = ob.profile.license_key
			n.id = ob.profile.id
			n["auth-token"] = ob.profile.auth_token
		end
		if type(ob.tls) == "table" and ob.tls.server_name then
			n.sni = ob.tls.server_name
		end
	elseif map_type == "socks" then
		n.type = "socks5"
		n.username = ob.username
		n.password = ob.password
		n["udp-over-tcp"] = (ob.udp_over_tcp == true) or (type(ob.udp_over_tcp) == "table" and ob.udp_over_tcp.enabled == true)
	elseif map_type == "http" then
		n.username = ob.username
		n.password = ob.password
	elseif map_type == "mieru" then
		n.username = ob.username
		n.password = ob.password
		n.transport = ob.transport
		n["port-range"] = type(ob.server_ports) == "table" and table.concat(ob.server_ports, ",") or ob.server_ports
		n.multiplexing = ob.multiplexing
		n["handshake-mode"] = ob.handshake_mode
		n.mtu = ob.mtu
	elseif map_type == "snell" then
		n.psk = ob.psk
		n.userkey = ob.userkey
		n.version = ob.version
		n.reuse = ob.reuse
		n.mode = ob.mode
		if ob.obfs_mode or ob.obfs_host then
			n["obfs-opts"] = { mode = ob.obfs_mode, host = ob.obfs_host }
		end
	elseif map_type == "sudoku" then
		n.key = ob.key
		n["aead-method"] = ob.aead_method
		n["table-type"] = ob.table_type
		n["padding-min"] = ob.padding_min
		n["padding-max"] = ob.padding_max
		n["custom-table"] = ob.custom_table
		n.multiplex = ob.multiplex
		if type(ob.http_mask) == "table" then
			n["http-mask"] = ob.http_mask.enabled == true
			n["http-mask-mode"] = ob.http_mask.mode
			n["http-mask-host"] = ob.http_mask.host
			n["path-root"] = ob.http_mask.path_root
			if type(ob.http_mask.tls) == "table" and ob.http_mask.tls.enabled then
				n.tls = true
				n.sni = ob.http_mask.tls.server_name
				n["skip-cert-verify"] = ob.http_mask.tls.insecure == true
			end
		end
	elseif map_type == "trusttunnel" then
		n.username = ob.username
		n.password = ob.password
		n.quic = ob.quic == true or nil
		n["health-check"] = ob.health_check
		n["congestion-controller"] = ob.congestion_controller
	end
	if ob.encryption and ob.encryption ~= "" then n.encryption = ob.encryption end
	if ob.tcp_fast_open == true then n.tfo = true end
	if type(ob.detour) == "string" and ob.detour ~= "" and ob.detour ~= "direct" then
		n["dialer-proxy"] = ob.detour
	end
	if type(ob.bind_interface) == "string" and ob.bind_interface ~= "" then
		n["interface-name"] = ob.bind_interface
	end
	if type(ob.transport) == "table" and (ob.transport.type == "mkcp" or ob.transport.type == "kcp") then
		local tr = ob.transport
		n.network = "kcp"
		n["kcp-opts"] = {
			headerType = tr.header_type,
			seed = tr.seed,
			mtu = tr.mtu,
			tti = tr.tti,
			uplinkCapacity = tr.uplink_capacity,
			downlinkCapacity = tr.downlink_capacity,
			congestion = tr.congestion,
			readBufferSize = tr.read_buffer_size,
			writeBufferSize = tr.write_buffer_size,
		}
	end
	return n, false
end

-- =============================================================================
-- Full Native Xray-core JSON Config & Xray JSON Array Subscription Converter
-- Supports classic vnext/servers, Xray v25+/v26 flattened settings, all Xray
-- streamSettings (raw/tcp HTTP obfs, ws, httpupgrade, xhttp/splithttp + extra +
-- downloadSettings, grpc, h2/http, kcp/mkcp, quic, tls + ECH + SPKI/Cert SHA256,
-- reality + publicKey/password + ML-DSA-65 pqv), WireGuard, and sockopt.dialerProxy.
-- =============================================================================

local XRAY_BUILTIN_PROTOCOLS = {
	freedom = true,
	blackhole = true,
	dns = true,
	loopback = true,
	["dokodemo-door"] = true,
}

local GENERIC_XRAY_TAGS = {
	[""] = true,
	proxy = true,
	out = true,
	outbound = true,
	node = true,
	default = true,
}

local function split_endpoint_host_port(ep, def_port)
	if type(ep) ~= "string" or ep == "" then return nil, def_port end
	ep = api.trim(ep)
	local h, p = ep:match("^%[([^%]]+)%]:(%d+)$")
	if h then return h, tonumber(p) or def_port end
	h = ep:match("^%[([^%]]+)%]$")
	if h then return h, def_port end
	h, p = ep:match("^([^:]+):(%d+)$")
	if h then return h, tonumber(p) or def_port end
	return ep, def_port
end

local function normalize_xray_xhttp_settings(xh)
	if type(xh) ~= "table" then return nil end
	local raw_ex = {}
	if type(xh.extra) == "table" then
		raw_ex = inherit(xh.extra)
	end
	local copy_keys = {
		"headers", "xPaddingBytes", "noGRPCHeader", "noSSEHeader",
		"xPaddingObfsMode", "xPaddingKey", "xPaddingHeader", "xPaddingPlacement", "xPaddingMethod",
		"uplinkHTTPMethod", "sessionPlacement", "sessionKey", "sessionIDTable", "sessionIDLength",
		"seqPlacement", "seqKey", "uplinkDataPlacement", "uplinkDataKey", "uplinkChunkSize",
		"scMaxEachPostBytes", "scMinPostsIntervalMs", "scMaxBufferedPosts", "scStreamUpServerSecs",
		"serverMaxHeaderBytes", "xmux", "downloadSettings",
	}
	for _, ck in ipairs(copy_keys) do
		if xh[ck] ~= nil and raw_ex[ck] == nil then
			raw_ex[ck] = xh[ck]
		end
	end
	local dl = raw_ex.downloadSettings or raw_ex.download
	if type(dl) == "table" then
		dl = inherit(dl)
		local rs = dl.realitySettings or dl.RealitySettings
		if type(rs) == "table" then
			rs = inherit(rs)
			if (not rs.publicKey or rs.publicKey == "") and rs.password and rs.password ~= "" then
				rs.publicKey = rs.password
			end
			dl.realitySettings = rs
		end
		if type(dl.splithttpSettings) == "table" and not dl.xhttpSettings then
			dl.xhttpSettings = dl.splithttpSettings
		end
		raw_ex.downloadSettings = dl
	end
	return {
		host = xh.host,
		path = xh.path,
		mode = xh.mode,
		raw_xray_extra = next(raw_ex) and raw_ex or nil,
	}
end

local function apply_xray_stream_settings(n, ss, ob_proxy_settings)
	if type(ss) ~= "table" then ss = {} end
	local net = tostring(ss.network or "tcp"):lower()
	if net == "raw" then net = "tcp" end
	if net == "mkcp" then net = "kcp" end
	if net == "splithttp" then net = "xhttp" end

	if net == "tcp" then
		local raw_s = ss.rawSettings or ss.tcpSettings
		local hdr = type(raw_s) == "table" and raw_s.header or nil
		if type(hdr) == "table" and tostring(hdr.type or ""):lower() == "http" then
			local req = type(hdr.request) == "table" and hdr.request or {}
			local req_hdrs = type(req.headers) == "table" and req.headers or {}
			local host_val = nil
			for hk, hv in pairs(req_hdrs) do
				if type(hk) == "string" and hk:lower() == "host" then
					host_val = hv
					break
				end
			end
			n.network = "http"
			n["http-opts"] = {
				host = host_val,
				path = req.path,
				headers = req_hdrs,
			}
		else
			n.network = "tcp"
		end
	elseif net == "ws" then
		local ws_s = type(ss.wsSettings) == "table" and ss.wsSettings or {}
		local hdrs = type(ws_s.headers) == "table" and inherit(ws_s.headers) or {}
		if ws_s.host and ws_s.host ~= "" and not hdrs.Host and not hdrs.host then
			hdrs.Host = ws_s.host
		end
		n.network = "ws"
		n["ws-opts"] = {
			path = ws_s.path or "/",
			host = ws_s.host,
			headers = next(hdrs) and hdrs or nil,
			["max-early-data"] = tonumber(ws_s.ed or ws_s.maxEarlyData),
			["early-data-header-name"] = ws_s.earlyDataHeaderName,
		}
	elseif net == "httpupgrade" then
		local hu_s = type(ss.httpupgradeSettings) == "table" and ss.httpupgradeSettings or {}
		n.network = "httpupgrade"
		n["httpupgrade-opts"] = {
			path = hu_s.path or "/",
			host = hu_s.host,
			headers = hu_s.headers,
		}
	elseif net == "http" or net == "h2" then
		local h2_s = type(ss.httpSettings) == "table" and ss.httpSettings or {}
		n.network = "h2"
		n["h2-opts"] = {
			host = h2_s.host,
			path = h2_s.path or "/",
		}
	elseif net == "grpc" then
		local gr_s = type(ss.grpcSettings) == "table" and ss.grpcSettings or {}
		n.network = "grpc"
		n["grpc-opts"] = {
			["grpc-service-name"] = gr_s.serviceName or "",
			["grpc-mode"] = (gr_s.multiMode == true) and "multi" or nil,
			authority = (gr_s.authority and gr_s.authority ~= "") and gr_s.authority or nil,
		}
	elseif net == "kcp" then
		local kcp_s = type(ss.kcpSettings) == "table" and ss.kcpSettings or {}
		local hdr_t = (type(kcp_s.header) == "table" and kcp_s.header.type) or kcp_s.headerType
		n.network = "kcp"
		n["kcp-opts"] = {
			headerType = (hdr_t and hdr_t ~= "dns") and hdr_t or nil,
			seed = kcp_s.seed,
			mtu = tonumber(kcp_s.mtu),
			tti = tonumber(kcp_s.tti),
			uplinkCapacity = tonumber(kcp_s.uplinkCapacity),
			downlinkCapacity = tonumber(kcp_s.downlinkCapacity),
			congestion = (kcp_s.congestion == true),
			readBufferSize = tonumber(kcp_s.readBufferSize),
			writeBufferSize = tonumber(kcp_s.writeBufferSize),
		}
	elseif net == "quic" then
		local q_s = type(ss.quicSettings) == "table" and ss.quicSettings or {}
		n.network = "quic"
		n["quic-opts"] = {
			security = q_s.security,
			key = q_s.key,
			headerType = type(q_s.header) == "table" and q_s.header.type or nil,
		}
	elseif net == "xhttp" then
		local xh_s = ss.xhttpSettings or ss.splithttpSettings
		n.network = "xhttp"
		n["xhttp-opts"] = normalize_xray_xhttp_settings(xh_s)
	end

	local sec = tostring(ss.security or ""):lower()
	if sec == "tls" then
		local ts = type(ss.tlsSettings) == "table" and ss.tlsSettings or {}
		n.tls = true
		n.servername = ts.serverName
		n.sni = ts.serverName
		n["skip-cert-verify"] = (ts.allowInsecure == true)
		n.alpn = ts.alpn
		if ts.fingerprint and ts.fingerprint ~= "" then
			n["client-fingerprint"] = ts.fingerprint
		end
		if ts.pinnedPeerCertSha256 and ts.pinnedPeerCertSha256 ~= "" then
			n.fingerprint = ts.pinnedPeerCertSha256
		end
		if ts.pinnedPeerCertPublicKeySha256 and ts.pinnedPeerCertPublicKeySha256 ~= "" then
			n["spki-fingerprint"] = ts.pinnedPeerCertPublicKeySha256
		end
		if ts.verifyPeerCertByName and ts.verifyPeerCertByName ~= "" then
			n["name-cert-verify"] = ts.verifyPeerCertByName
		end
		if ts.echConfigList and ts.echConfigList ~= "" then
			n["ech-opts"] = { enable = true, config = ts.echConfigList }
		end
	elseif sec == "reality" then
		local rs = type(ss.realitySettings) == "table" and ss.realitySettings or {}
		local pbk = (rs.publicKey and rs.publicKey ~= "") and rs.publicKey or rs.password
		n.tls = true
		n.servername = rs.serverName
		n.sni = rs.serverName
		n["client-fingerprint"] = (rs.fingerprint and rs.fingerprint ~= "") and rs.fingerprint or "chrome"
		n["reality-opts"] = {
			["public-key"] = pbk,
			["short-id"] = rs.shortId or "",
			["spider-x"] = rs.spiderX,
			["mldsa65-verify"] = rs.mldsa65Verify,
			["support-x25519mlkem768"] = (rs.supportX25519MLKEM768 == true),
		}
	end

	local sockopt = type(ss.sockopt) == "table" and ss.sockopt or {}
	if sockopt.tcpFastOpen == true or sockopt.tcpFastOpen == 1 then
		n.tfo = true
	end
	local dp = sockopt.dialerProxy or (type(ob_proxy_settings) == "table" and ob_proxy_settings.tag)
	if type(dp) == "string" and dp ~= "" and dp ~= "direct" and dp ~= "freedom" then
		n["dialer-proxy"] = dp
	end
	if type(sockopt.interface) == "string" and sockopt.interface ~= "" then
		n["interface-name"] = sockopt.interface
	end
end

local function convert_xray_outbound_to_clash_list(ob, resolved_name)
	if type(ob) ~= "table" or type(ob.protocol) ~= "string" then return nil, false end
	local proto = ob.protocol:lower()
	if XRAY_BUILTIN_PROTOCOLS[proto] then
		return nil, true
	end
	local st = type(ob.settings) == "table" and ob.settings or {}
	local ss = type(ob.streamSettings) == "table" and ob.streamSettings or nil
	local base_name = resolved_name or ob.tag or proto
	local out = {}

	if proto == "vless" or proto == "vmess" then
		local vnext = (type(st.vnext) == "table" and #st.vnext > 0) and st.vnext or nil
		if vnext then
			for vi, vn in ipairs(vnext) do
				local users = (type(vn.users) == "table" and #vn.users > 0) and vn.users or { vn }
				for ui, u in ipairs(users) do
					local nm = (#vnext == 1 and #users == 1) and base_name or string.format("%s-%d", base_name, #out + 1)
					local n = {
						type = proto,
						name = nm,
						server = vn.address,
						port = tonumber(vn.port) or vn.port,
						uuid = u.id,
					}
					if proto == "vless" then
						n.flow = u.flow
						n.encryption = u.encryption
					else
						n.alterId = tonumber(u.alterId) or 0
						n.cipher = u.security or "auto"
					end
					apply_xray_stream_settings(n, ss, ob.proxySettings)
					out[#out + 1] = n
				end
			end
		elseif st.address then
			local n = {
				type = proto,
				name = base_name,
				server = st.address,
				port = tonumber(st.port) or st.port,
				uuid = st.id or st.uuid,
			}
			if proto == "vless" then
				n.flow = st.flow
				n.encryption = st.encryption
			else
				n.alterId = tonumber(st.alterId) or 0
				n.cipher = st.security or "auto"
			end
			apply_xray_stream_settings(n, ss, ob.proxySettings)
			out[#out + 1] = n
		end
	elseif proto == "trojan" or proto == "shadowsocks" or proto == "ss" then
		local ctype = (proto == "trojan") and "trojan" or "ss"
		local srvs = (type(st.servers) == "table" and #st.servers > 0) and st.servers or (st.address and { st } or nil)
		if srvs then
			for idx, sv in ipairs(srvs) do
				local n = {
					type = ctype,
					name = (#srvs == 1) and base_name or string.format("%s-%d", base_name, idx),
					server = sv.address,
					port = tonumber(sv.port) or sv.port,
					password = sv.password,
				}
				if ctype == "ss" then
					n.cipher = sv.method or sv.cipher
					if sv.uot == true then n["udp-over-tcp"] = true end
				end
				apply_xray_stream_settings(n, ss, ob.proxySettings)
				out[#out + 1] = n
			end
		end
	elseif proto == "socks" or proto == "http" then
		local ctype = (proto == "socks") and "socks5" or "http"
		local srvs = (type(st.servers) == "table" and #st.servers > 0) and st.servers or (st.address and { st } or nil)
		if srvs then
			for idx, sv in ipairs(srvs) do
				local usr = sv.user or (type(sv.users) == "table" and sv.users[1] and sv.users[1].user)
				local pwd = sv.pass or (type(sv.users) == "table" and sv.users[1] and sv.users[1].pass)
				local n = {
					type = ctype,
					name = (#srvs == 1) and base_name or string.format("%s-%d", base_name, idx),
					server = sv.address,
					port = tonumber(sv.port) or sv.port,
					username = usr,
					password = pwd,
				}
				apply_xray_stream_settings(n, ss, ob.proxySettings)
				out[#out + 1] = n
			end
		end
	elseif proto == "wireguard" then
		local peer = type(st.peers) == "table" and st.peers[1] or nil
		if peer and peer.endpoint then
			local h, p = split_endpoint_host_port(peer.endpoint, 51820)
			local ip4, ip6 = nil, nil
			local addrs = type(st.address) == "table" and st.address or { st.address }
			for _, a in ipairs(addrs) do
				if type(a) == "string" and a ~= "" then
					if a:find(":", 1, true) then ip6 = ip6 or a else ip4 = ip4 or a end
				end
			end
			local n = {
				type = "wireguard",
				name = base_name,
				server = h,
				port = p,
				["private-key"] = st.secretKey,
				["public-key"] = peer.publicKey,
				["pre-shared-key"] = peer.preSharedKey,
				["persistent-keepalive"] = peer.keepAlive,
				ip = ip4,
				ipv6 = ip6,
				mtu = tonumber(st.mtu),
				reserved = st.reserved,
			}
			apply_xray_stream_settings(n, ss, ob.proxySettings)
			out[#out + 1] = n
		end
	elseif proto == "hysteria2" or proto == "hysteria" then
		local hy_s = (type(ss) == "table" and type(ss.hysteriaSettings) == "table") and ss.hysteriaSettings or {}
		local n = {
			type = "hysteria2",
			name = base_name,
			server = st.address,
			port = tonumber(st.port) or st.port,
			password = hy_s.auth or st.auth or st.password,
			up = hy_s.up or st.up,
			down = hy_s.down or st.down,
		}
		apply_xray_stream_settings(n, ss, ob.proxySettings)
		out[#out + 1] = n
	else
		return nil, false
	end
	return (#out > 0) and out or nil, false
end

local function extract_xray_config_entries(cfg_obj, idx_hint, push_skip)
	if type(cfg_obj) ~= "table" then return {} end
	local top_rmk = api.trim(tostring(cfg_obj.remarks or cfg_obj.ps or cfg_obj.name or ""))
	local obs = type(cfg_obj.outbounds) == "table" and cfg_obj.outbounds or nil
	if not obs and type(cfg_obj.protocol) == "string" then
		obs = { cfg_obj }
	end
	if not obs then return {} end

	-- Count real proxy outbounds and map original Xray tags -> final node names for dialerProxy resolution
	local proxy_obs = {}
	for _, ob in ipairs(obs) do
		if type(ob) == "table" and type(ob.protocol) == "string" and not XRAY_BUILTIN_PROTOCOLS[ob.protocol:lower()] then
			proxy_obs[#proxy_obs + 1] = ob
		end
	end
	local tag_name_map = {}
	for i, ob in ipairs(proxy_obs) do
		local raw_tag = api.trim(tostring(ob.tag or ""))
		local final_nm
		if #proxy_obs == 1 then
			if top_rmk ~= "" then
				final_nm = top_rmk
			elseif raw_tag ~= "" and not GENERIC_XRAY_TAGS[raw_tag:lower()] then
				final_nm = raw_tag
			else
				final_nm = string.format("%s-%s", ob.protocol:upper(), tostring(idx_hint or i))
			end
		else
			local clean_tag = (raw_tag ~= "") and raw_tag or string.format("%s-%d", ob.protocol, i)
			if top_rmk ~= "" and not GENERIC_XRAY_TAGS[clean_tag:lower()] then
				final_nm = top_rmk .. " - " .. clean_tag
			elseif top_rmk ~= "" and i == 1 then
				final_nm = top_rmk
			else
				final_nm = clean_tag
			end
		end
		ob._resolved_kwall_name = final_nm
		if raw_tag ~= "" then
			tag_name_map[raw_tag] = final_nm
		end
	end

	local entries = {}
	for _, ob in ipairs(obs) do
		if type(ob) == "table" and type(ob.protocol) == "string" then
			local list, is_builtin = convert_xray_outbound_to_clash_list(ob, ob._resolved_kwall_name)
			ob._resolved_kwall_name = nil
			if list then
				for _, cnode in ipairs(list) do
					if cnode["dialer-proxy"] and tag_name_map[cnode["dialer-proxy"]] then
						cnode["dialer-proxy"] = tag_name_map[cnode["dialer-proxy"]]
					end
					entries[#entries + 1] = cnode
				end
			elseif not is_builtin and push_skip then
				push_skip(ob.tag or top_rmk or ob.protocol, "不支持的 Xray 协议或参数 (" .. tostring(ob.protocol) .. ")")
			end
		end
	end
	return entries
end

local function extract_xray_sub_dns(data)
	local cfg = (type(data) == "table" and data.dns) and data or (type(data) == "table" and type(data[1]) == "table" and data[1]) or nil
	local dns = type(cfg) == "table" and cfg.dns or nil
	if type(dns) ~= "table" or type(dns.servers) ~= "table" then return nil end
	for _, srv in ipairs(dns.servers) do
		local addr = nil
		if type(srv) == "string" then
			addr = srv
		elseif type(srv) == "table" and type(srv.address) == "string" and (not srv.domains or #srv.domains == 0) then
			addr = srv.address
		end
		if addr and addr ~= "" and not addr:find("^https%+local://") and addr ~= "localhost" then
			if addr:find("^https://") then
				local ep = parse_dns_endpoint(addr)
				if ep and not is_unspecified_dns(ep.host) and not is_loopback_dns(ep.host) and not is_public_dns_host(ep.host) then
					api.log("订阅转换 → 已提取 Xray 配置专属节点 DNS：" .. ep.url)
					return { domain_resolver = "https", domain_resolver_dns_https = ep.url }
				end
			else
				local ep = parse_dns_endpoint(addr)
				if ep and api.datatypes.ip4addr(ep.host) and not is_unspecified_dns(ep.host) and not is_loopback_dns(ep.host) and not is_public_dns_host(ep.host) then
					local d_addr = ep.host .. ":" .. ep.port
					api.log("订阅转换 → 已提取 Xray 配置专属节点 DNS：" .. ep.protocol .. "://" .. d_addr)
					return { domain_resolver = ep.protocol, domain_resolver_dns = d_addr }
				end
			end
		end
	end
	return nil
end

local function extract_singbox_sub_dns(data)
	local dns = type(data) == "table" and data.dns or nil
	if type(dns) ~= "table" or type(dns.servers) ~= "table" then return nil end
	for _, srv in ipairs(dns.servers) do
		if type(srv) == "table" then
			local detour = tostring(srv.detour or "")
			if detour == "" or detour == "direct" then
				local endpoint = nil
				if type(srv.address) == "string" and srv.address ~= "" then
					endpoint = parse_dns_endpoint(srv.address)
				elseif type(srv.server) == "string" and srv.server ~= "" then
					local st = tostring(srv.type or "udp"):lower()
					if st == "udp" or st == "tcp" or st == "https" then
						local p = tonumber(srv.server_port) or (st == "https" and 443 or 53)
						local path = (st == "https") and (srv.path or "/dns-query") or ""
						local h = srv.server:find(":", 1, true) and ("[" .. srv.server .. "]") or srv.server
						endpoint = parse_dns_endpoint(st .. "://" .. h .. ":" .. tostring(p) .. path)
					end
				end
				if endpoint and not is_unspecified_dns(endpoint.host) and not is_loopback_dns(endpoint.host) and not is_public_dns_host(endpoint.host) then
					if endpoint.protocol == "https" then
						api.log("订阅转换 → 已提取 Sing-Box 订阅专属节点 DNS：" .. endpoint.url)
						return { domain_resolver = "https", domain_resolver_dns_https = endpoint.url }
					elseif api.datatypes.ip4addr(endpoint.host) then
						local addr = endpoint.host .. ":" .. endpoint.port
						api.log("订阅转换 → 已提取 Sing-Box 订阅专属节点 DNS：" .. endpoint.protocol .. "://" .. addr)
						return { domain_resolver = endpoint.protocol, domain_resolver_dns = addr }
					end
				end
			end
		end
	end
	return nil
end

function normalize_malformed_sub_url(raw_input)
	local s = api.trim(tostring(raw_input or ""))
		:gsub("^\239\187\191", "")
		:gsub("\226\128\139", "")
		:gsub("\226\128\140", "")
		:gsub("\226\128\141", "")
	s = api.trim(s)
	if #s >= 2 then
		local c1, c2 = s:sub(1, 1), s:sub(-1)
		if (c1 == '"' and c2 == '"') or (c1 == "'" and c2 == "'") or (c1 == "`" and c2 == "`") then
			s = api.trim(s:sub(2, -2))
		end
	end
	if s:lower():match("^https?://") then
		local pre_frag, frag = s:match("^([^#]+)(#.*)$")
		if not pre_frag then pre_frag, frag = s, "" end
		if not pre_frag:find("?", 1, true) then
			local prefix, rest = pre_frag:match("^(https?://[^/]+/[^&]*)&([%w_%-]+=.*)$")
			if prefix and rest then
				s = prefix .. "?" .. rest .. frag
			end
		end
	end
	return s
end

function unwrap_import_url(raw_input)
	local s = normalize_malformed_sub_url(raw_input)
	if s == "" or s:find("[\r\n]") then return nil end
	local lower = s:lower()

	local function host_of(u)
		return u:match("^https?://([^/:?#]+)") or ""
	end

	local function get_query_param(qs, key)
		if not qs or qs == "" then return nil end
		for pair in qs:gmatch("[^&]+") do
			local k, v = pair:match("^([^=]+)=(.*)$")
			if k and k:lower() == key:lower() and v ~= "" then
				return api.UrlDecode(v)
			end
		end
		return nil
	end

	if lower:find("^https?://") then
		local base_u, frag = s:match("^(https?://[^#]+)#(.*)$")
		local clean_u = base_u or s
		local h = host_of(clean_u)
		if h == "" then return nil end
		local name = ""
		local named = false
		if frag and frag ~= "" then
			name = api.trim(api.UrlDecode(frag))
			named = (name ~= "")
		end
		if name == "" then
			local qs = clean_u:match("%?([^#]+)")
			local qn = get_query_param(qs, "name") or get_query_param(qs, "title") or get_query_param(qs, "remarks")
			if qn and api.trim(qn) ~= "" then
				name = api.trim(qn)
				named = true
			end
		end
		if name == "" then name = h end
		return { url = clean_u, name = name, named = named }
	end

	if lower:find("^shadowrocket://add/sub://") then
		local sr_b64 = s:sub(26)
		local sr_q = sr_b64:match("%?(.+)$")
		local sr_frag = sr_b64:match("#(.*)$")
		sr_b64 = sr_b64:gsub("[?#].*$", "")
		local ok_sr, sr_dec = pcall(api.base64Decode, sr_b64)
		if ok_sr and sr_dec and sr_dec:lower():find("^https?://") then
			local sub_res = unwrap_import_url(sr_dec)
			if sub_res then
				local rmk = get_query_param(sr_q, "remark") or get_query_param(sr_q, "remarks") or (sr_frag and api.UrlDecode(sr_frag))
				if rmk and api.trim(rmk) ~= "" then
					sub_res.name = api.trim(rmk)
					sub_res.named = true
				end
				sub_res.unwrapped = true
				return sub_res
			end
		end
	end

	local scheme_Rest = lower:match("^clash://(.*)$")
		or lower:match("^clashmeta://(.*)$")
		or lower:match("^mihomo://(.*)$")
		or lower:match("^sing%-box://(.*)$")
		or lower:match("^hiddify://(.*)$")
		or lower:match("^surfboard://(.*)$")
		or lower:match("^surge3?://(.*)$")
		or lower:match("^stash://(.*)$")
		or lower:match("^v2rayng://(.*)$")
		or lower:match("^v2rayn://(.*)$")
		or lower:match("^xray://(.*)$")
		or lower:match("^streisand://(.*)$")
		or lower:match("^v2box://(.*)$")
		or lower:match("^shadowrocket://(.*)$")
	if scheme_Rest then
		local orig_rest = s:match("^[%w%-]+://(.*)$") or ""
		local frag = orig_rest:match("#(.*)$")
		local no_frag = orig_rest:gsub("#.*$", "")
		local qs = no_frag:match("%?(.+)$")
		local target = get_query_param(qs, "url")
		if not target or not target:lower():find("^https?://") then
			-- hiddify://import/https://example.com/sub#Name
			local inline_u = no_frag:match("(https?://.+)$")
			if inline_u then target = inline_u end
		end
		if target and target:lower():find("^https?://") then
			local sub_res = unwrap_import_url(target)
			if sub_res then
				local qn = get_query_param(qs, "name") or (frag and api.UrlDecode(frag))
				if qn and api.trim(qn) ~= "" then
					sub_res.name = api.trim(qn)
					sub_res.named = true
				end
				sub_res.unwrapped = true
				return sub_res
			end
		end
		return nil
	end

	if lower:find("^sub://") then
		local payload = s:sub(7)
		local frag = payload:match("#(.*)$")
		payload = payload:gsub("#.*$", "")
		local ok_b, dec = pcall(api.base64Decode, payload)
		if ok_b and dec and dec:lower():find("^https?://") then
			local sub_res = unwrap_import_url(dec)
			if sub_res then
				if frag and api.trim(api.UrlDecode(frag)) ~= "" then
					sub_res.name = api.trim(api.UrlDecode(frag))
					sub_res.named = true
				end
				sub_res.unwrapped = true
				return sub_res
			end
		end
	end
	return nil
end

local function match_clash_regex_filter(name, pattern_str)
	if not pattern_str or pattern_str == "" then return true end
	local target = tostring(name or "")
	local pat = tostring(pattern_str)
	local nocase = false
	if pat:find("^%(%?i%)") then
		nocase = true
		pat = pat:sub(5)
	end
	local hay = nocase and target:lower() or target
	for alt in pat:gmatch("[^|]+") do
		local sub = api.trim(alt)
		if sub ~= "" then
			if sub:find("^%(%?i%)") then
				sub = sub:sub(5)
				hay = target:lower()
				sub = sub:lower()
			elseif nocase then
				sub = sub:lower()
			end
			-- Try safe plain substring if no Lua pattern metacharacters, else pcall Lua find
			local has_meta = sub:find("[%^%$%(%)%%%.%[%]%*%+%-%?]")
			if not has_meta then
				if hay:find(sub, 1, true) then return true end
			else
				-- Convert common PCRE \d \s \. escapes to Lua pattern equivalents
				local lua_p = sub:gsub("\\d", "%%d"):gsub("\\s", "%%s"):gsub("\\([%.%-%+%*%?%[%]%(%)%^%$])", "%%%1")
				local ok, pos = pcall(string.find, hay, lua_p)
				if ok and pos then return true end
				if hay:find(sub, 1, true) then return true end
			end
		end
	end
	return false
end

local function looks_like_share_uris(txt)
	local first = txt:match("^[^\r\n]+") or ""
	local scheme = first:lower():match("^%s*([%w%+%-]+)://")
	if scheme then
		local known = {
			vmess = true, vless = true, trojan = true, ss = true,
			hysteria2 = true, hy2 = true, hysteria = true, tuic = true, anytls = true,
			wireguard = true, wg = true, socks = true, socks5 = true, socks5h = true,
			http = true, https = true, masque = true, warp = true, mieru = true, mierus = true,
			sudoku = true, trusttunnel = true, snell = true,
			["naive+https"] = true, ["naive+quic"] = true,
		}
		if known[scheme] then return true end
	end
	return false
end

local function classify_json_config_table(j_tbl)
	if type(j_tbl) ~= "table" then return nil end
	-- 1. JSON Array: Xray multi-config subscription [ {remarks, outbounds}, ... ] or raw outbound array [ {protocol/...}, ... ]
	if type(j_tbl[1]) == "table" then
		local first = j_tbl[1]
		if type(first.outbounds) == "table" or type(first.protocol) == "string" then
			local sample_ob = (type(first.outbounds) == "table" and first.outbounds[1]) or first
			if type(sample_ob) == "table" and type(sample_ob.protocol) == "string" then
				return "xray_array"
			elseif type(sample_ob) == "table" and type(sample_ob.type) == "string" then
				return "singbox_array"
			end
		elseif type(first.type) == "string" and (first.server or first.address or first.peers or first.profile) then
			return "singbox_outbound_array"
		end
	end
	-- 2. SIP008 Shadowsocks JSON { version = 1, servers = [ { server, server_port, password, method } ] }
	if type(j_tbl.servers) == "table" and type(j_tbl.servers[1]) == "table" and j_tbl.servers[1].server_port then
		return "sip008"
	end
	-- 3. Full Config Object with outbounds[] / endpoints[]
	if (type(j_tbl.outbounds) == "table" or type(j_tbl.endpoints) == "table") and type(j_tbl.proxies) ~= "table" then
		for _, ob in ipairs(type(j_tbl.outbounds) == "table" and j_tbl.outbounds or {}) do
			if type(ob) == "table" then
				if type(ob.protocol) == "string" and (ob.settings ~= nil or ob.streamSettings ~= nil or XRAY_BUILTIN_PROTOCOLS[ob.protocol:lower()]) then
					return "xray"
				elseif type(ob.type) == "string" then
					return "singbox"
				end
			end
		end
		if type(j_tbl.endpoints) == "table" then
			return "singbox"
		end
	end
	-- 4. Single Bare Outbound Object pasted directly
	if type(j_tbl.protocol) == "string" and (type(j_tbl.settings) == "table" or type(j_tbl.streamSettings) == "table") then
		return "xray_single_ob"
	elseif type(j_tbl.type) == "string" and (j_tbl.server or j_tbl.address or j_tbl.peers or j_tbl.profile) then
		return "singbox_single_ob"
	end
	return nil
end


-- [[ r53 Top 1A: Quote-Aware Surge / Surfboard .conf & [Proxy] Line Parser (Zero Nested-URL SSRF) ]]

local _SURGE_KNOWN_PROTOCOLS = {
	direct = true, reject = true, ["reject-tinygif"] = true,
	http = true, https = true, ["h2-connect"] = true,
	socks5 = true, ["socks5-tls"] = true,
	ss = true, shadowsocks = true, custom = true,
	vmess = true, vless = true, trojan = true,
	hysteria2 = true, ["tuic-v5"] = true, tuic = true,
	anytls = true, snell = true, wireguard = true,
}

local function _surge_unquote(s)
	s = api.trim(tostring(s or ""))
	local len = #s
	if len >= 2 then
		local q = s:sub(1, 1)
		if (q == '"' or q == "'") and s:sub(len, len) == q then
			local inner = s:sub(2, len - 1)
			if q == '"' then
				inner = inner:gsub('\\"', '"'):gsub('\\\\', '\\')
			end
			return inner
		end
	end
	return s
end

-- Strip inline `#`, `;`, or `//` comments outside quotes (without breaking `https://` URLs!)
local function _strip_surge_inline_comment(line)
	local s = tostring(line or "")
	local len = #s
	local in_q = nil
	local i = 1
	while i <= len do
		local ch = s:sub(i, i)
		if in_q then
			if ch == "\\" and i < len then
				i = i + 2
			else
				if ch == in_q then in_q = nil end
				i = i + 1
			end
		else
			if ch == '"' or ch == "'" then
				in_q = ch
				i = i + 1
			elseif ch == "#" or ch == ";" then
				return api.trim(s:sub(1, i - 1))
			elseif ch == "/" and s:sub(i + 1, i + 1) == "/" then
				local prev = (i > 1) and s:sub(i - 1, i - 1) or ""
				if prev ~= ":" then
					return api.trim(s:sub(1, i - 1))
				end
				i = i + 2
			else
				i = i + 1
			end
		end
	end
	return api.trim(s)
end

-- Split `Name = rhs` respecting quoted proxy names containing `=` or `,`
local function _split_surge_assignment(line)
	local s = _strip_surge_inline_comment(line)
	if s == "" then return nil, nil end
	local len = #s
	local in_q = nil
	local i = 1
	while i <= len do
		local ch = s:sub(i, i)
		if in_q then
			if ch == "\\" and i < len then
				i = i + 2
			else
				if ch == in_q then in_q = nil end
				i = i + 1
			end
		else
			if ch == '"' or ch == "'" then
				in_q = ch
				i = i + 1
			elseif ch == "=" then
				local lhs = _surge_unquote(s:sub(1, i - 1))
				local rhs = api.trim(s:sub(i + 1))
				if lhs ~= "" and rhs ~= "" then
					return lhs, rhs
				end
				return nil, nil
			else
				i = i + 1
			end
		end
	end
	return nil, nil
end

-- Split comma-separated tokens respecting quotes and parenthesized `peer = (...)` groups
local function _split_surge_csv_tokens(rhs)
	local tokens = {}
	local s = tostring(rhs or "")
	local len = #s
	local in_q = nil
	local paren_depth = 0
	local buf = {}
	local i = 1
	while i <= len do
		local ch = s:sub(i, i)
		if in_q then
			if ch == "\\" and i < len then
				buf[#buf + 1] = ch
				buf[#buf + 1] = s:sub(i + 1, i + 1)
				i = i + 2
			else
				buf[#buf + 1] = ch
				if ch == in_q then in_q = nil end
				i = i + 1
			end
		else
			if ch == '"' or ch == "'" then
				in_q = ch
				buf[#buf + 1] = ch
				i = i + 1
			elseif ch == "(" then
				paren_depth = paren_depth + 1
				buf[#buf + 1] = ch
				i = i + 1
			elseif ch == ")" then
				if paren_depth > 0 then paren_depth = paren_depth - 1 end
				buf[#buf + 1] = ch
				i = i + 1
			elseif ch == "," and paren_depth == 0 then
				tokens[#tokens + 1] = api.trim(table.concat(buf))
				buf = {}
				i = i + 1
			else
				buf[#buf + 1] = ch
				i = i + 1
			end
		end
	end
	local tail = api.trim(table.concat(buf))
	if tail ~= "" then tokens[#tokens + 1] = tail end
	return tokens
end

local function _parse_surge_kv_token(tok)
	local k, v = _split_surge_assignment(tok)
	if k and v then
		return k:lower(), _surge_unquote(v)
	end
	return nil, _surge_unquote(tok)
end

local function _to_bool(v, def)
	if v == nil then return def end
	local s = tostring(v):lower()
	if s == "true" or s == "1" or s == "yes" or s == "on" then return true end
	if s == "false" or s == "0" or s == "no" or s == "off" then return false end
	return def
end

local function _parse_ws_headers_str(raw_hdrs)
	if type(raw_hdrs) ~= "string" or raw_hdrs == "" then return nil, nil end
	local hdrs = {}
	local host_val = nil
	-- Surfboard uses `Key:Val|Key2:Val2` (or `;` in h2-connect)
	local sep = raw_hdrs:find("|", 1, true) and "|" or ";"
	for part in raw_hdrs:gmatch("[^" .. sep .. "]+") do
		local hk, hv = part:match("^%s*([^:]+)%s*:%s*(.-)%s*$")
		if hk and hv and hk ~= "" then
			hdrs[hk] = hv
			if hk:lower() == "host" and hv ~= "" then
				host_val = hv
			end
		end
	end
	return next(hdrs) and hdrs or nil, host_val
end

function detect_surge_surfboard_format(raw)
	if type(raw) ~= "string" or raw == "" then return false end
	local sample = raw:sub(1, 32768):gsub("^\239\187\191", "")
	if sample:find("^%s*#!MANAGED%-CONFIG%s") then
		return true
	end
	for line in sample:gmatch("[^\r\n]+") do
		local t = api.trim(line)
		if t ~= "" then
			local sec = t:match("^%[([%w%s%-_]+)%]$")
			if sec then
				local sl = sec:lower()
				if sl == "proxy" or sl == "general" or sl == "proxy group" or sl == "panel" or sl:find("^wireguard%s+") then
					return true
				end
			else
				local c1 = t:sub(1, 1)
				if c1 ~= "#" and c1 ~= ";" and t:sub(1, 2) ~= "//" and not t:find("://", 1, true) then
					local lhs, rhs = _split_surge_assignment(t)
					if lhs and rhs then
						local toks = _split_surge_csv_tokens(rhs)
						local p0 = toks[1] and _surge_unquote(toks[1]):lower() or ""
						if _SURGE_KNOWN_PROTOCOLS[p0] and p0 ~= "direct" and p0 ~= "reject" and p0 ~= "reject-tinygif" then
							return true
						end
					end
				end
			end
		end
	end
	return false
end

local function _parse_surge_proxy_line(name, rhs, wg_sections, push_skip)
	local toks = _split_surge_csv_tokens(rhs)
	if #toks == 0 then return nil, false end
	local proto = _surge_unquote(toks[1]):lower()
	if not _SURGE_KNOWN_PROTOCOLS[proto] then
		if push_skip then push_skip(name, "不支持的 Surge 协议 (" .. tostring(proto) .. ")") end
		return nil, false
	end
	if proto == "direct" or proto == "reject" or proto == "reject-tinygif" then
		return nil, true
	end

	local pos_args = {}
	local kv = {}
	for i = 2, #toks do
		local k, v = _parse_surge_kv_token(toks[i])
		if k then
			kv[k] = v
		else
			pos_args[#pos_args + 1] = v
		end
	end

	if proto == "wireguard" then
		local sec_name = kv["section-name"] or ""
		local wg = (sec_name ~= "" and wg_sections) and (wg_sections[sec_name] or wg_sections[sec_name:lower()]) or nil
		if not wg or not wg.server or not wg.port or not wg.private_key or not wg.public_key then
			if push_skip then push_skip(name, "缺少关联的 [WireGuard " .. tostring(sec_name) .. "] 配置段或密钥不完整") end
			return nil, false
		end
		return {
			type = "wireguard",
			name = name,
			server = wg.server,
			port = tonumber(wg.port) or wg.port,
			["private-key"] = wg.private_key,
			["public-key"] = wg.public_key,
			["pre-shared-key"] = wg.preshared_key,
			ip = wg.self_ip,
			ipv6 = wg.self_ip_v6,
			mtu = tonumber(wg.mtu) or 1280,
			["persistent-keepalive"] = tonumber(wg.keepalive),
			udp = true,
		}, false
	end

	local server = pos_args[1] or kv.server
	local port = tonumber(pos_args[2] or kv.port) or (pos_args[2] or kv.port)
	if not server or server == "" or not port or tostring(port) == "" then
		if push_skip then push_skip(name, "节点缺少服务器地址或端口") end
		return nil, false
	end

	local node = {
		name = name,
		server = server,
		port = port,
	}

	-- Common TLS & transport fields
	local sni_raw = kv.sni or kv.servername
	if sni_raw and sni_raw:lower() == "off" then
		node["disable-sni"] = true
	elseif sni_raw and sni_raw ~= "" then
		node.sni = sni_raw
		node.servername = sni_raw
	end
	if kv["skip-cert-verify"] ~= nil then
		node["skip-cert-verify"] = _to_bool(kv["skip-cert-verify"], false)
	end
	if kv["server-cert-fingerprint-sha256"] and kv["server-cert-fingerprint-sha256"] ~= "" then
		node.fingerprint = kv["server-cert-fingerprint-sha256"]:gsub("%s+", "")
	end
	if kv["server-cert-verify-name"] and kv["server-cert-verify-name"] ~= "" then
		node["name-cert-verify"] = kv["server-cert-verify-name"]
	end
	if kv.alpn and kv.alpn ~= "" then
		local alpn_list = {}
		for a in kv.alpn:gmatch("[^,%s]+") do alpn_list[#alpn_list + 1] = a end
		if #alpn_list > 0 then node.alpn = alpn_list end
	end
	if kv.tfo ~= nil then
		node.tfo = _to_bool(kv.tfo, false)
	end
	if kv["underlying-proxy"] and kv["underlying-proxy"] ~= "" then
		local up = kv["underlying-proxy"]
		if up:upper() ~= "DIRECT" and up:upper() ~= "REJECT" then
			node["dialer-proxy"] = up
		end
	end

	-- Explicit UDP capability tracking (Top 5)
	if kv["udp-relay"] ~= nil then
		node.udp = _to_bool(kv["udp-relay"], true)
	end

	local function apply_ws_grpc_transport()
		if _to_bool(kv.ws, false) then
			local hdrs, host_h = _parse_ws_headers_str(kv["ws-headers"])
			local is_hu = _to_bool(kv["ws-http-upgrade"], false)
			node.network = is_hu and "httpupgrade" or "ws"
			node["ws-opts"] = {
				path = (kv["ws-path"] and kv["ws-path"] ~= "") and kv["ws-path"] or "/",
				headers = hdrs,
				host = host_h,
				["v2ray-http-upgrade"] = is_hu or nil,
			}
			if node.tls and not node.sni and host_h and host_h ~= "" then
				node.sni = host_h
				node.servername = host_h
			end
		elseif _to_bool(kv.grpc, false) then
			node.network = "grpc"
			node["grpc-opts"] = {
				["grpc-service-name"] = kv["grpc-service-name"] or "",
				["grpc-mode"] = kv["grpc-mode"],
			}
		end
	end

	if proto == "ss" or proto == "shadowsocks" or proto == "custom" then
		node.type = "ss"
		node.cipher = kv["encrypt-method"] or pos_args[3]
		node.password = kv.password or pos_args[4]
		if not node.cipher or not node.password then
			if push_skip then push_skip(name, "Shadowsocks 缺少加密方式或密码") end
			return nil, false
		end
		if kv.obfs and (kv.obfs:lower() == "http" or kv.obfs:lower() == "tls") then
			node.plugin = "obfs"
			node["plugin-opts"] = {
				mode = kv.obfs:lower(),
				host = kv["obfs-host"] or "cloudfront.net",
				path = kv["obfs-uri"],
			}
		end
	elseif proto == "vmess" then
		node.type = "vmess"
		node.uuid = kv.username or kv.uuid or pos_args[3]
		if not node.uuid or node.uuid == "" then
			if push_skip then push_skip(name, "VMess 缺少 UUID") end
			return nil, false
		end
		node.alterId = _to_bool(kv["vmess-aead"], true) and 0 or (tonumber(kv["alter-id"]) or 0)
		node.cipher = kv["encrypt-method"] or "auto"
		node.tls = _to_bool(kv.tls, false)
		apply_ws_grpc_transport()
	elseif proto == "vless" then
		node.type = "vless"
		node.uuid = kv.username or kv.uuid or pos_args[3]
		if not node.uuid or node.uuid == "" then
			if push_skip then push_skip(name, "VLESS 缺少 UUID") end
			return nil, false
		end
		if kv["reality-public-key"] and kv["reality-public-key"] ~= "" then
			node.tls = true
			node["reality-opts"] = {
				["public-key"] = kv["reality-public-key"],
				["short-id"] = kv["reality-short-id"] or "",
			}
			node["client-fingerprint"] = kv["client-fingerprint"] or "chrome"
		else
			node.tls = _to_bool(kv.tls, false)
		end
		if kv.flow and kv.flow ~= "" then node.flow = kv.flow end
		if kv.encryption and kv.encryption ~= "" and kv.encryption ~= "none" then
			node.encryption = kv.encryption
		end
		apply_ws_grpc_transport()
	elseif proto == "trojan" then
		node.type = "trojan"
		node.password = kv.password or pos_args[3]
		if not node.password or node.password == "" then
			if push_skip then push_skip(name, "Trojan 缺少密码") end
			return nil, false
		end
		node.tls = true
		apply_ws_grpc_transport()
	elseif proto == "hysteria2" then
		node.type = "hysteria2"
		node.password = kv.password or pos_args[3]
		if not node.password or node.password == "" then
			if push_skip then push_skip(name, "Hysteria2 缺少密码") end
			return nil, false
		end
		node.tls = true
		if kv["download-bandwidth"] then node.down = kv["download-bandwidth"] end
		if kv["upload-bandwidth"] then node.up = kv["upload-bandwidth"] end
		if kv["port-hopping"] and kv["port-hopping"] ~= "" then
			node.ports = kv["port-hopping"]:gsub(";", ","):gsub("%s+", "")
		end
		if kv["port-hopping-interval"] and tonumber(kv["port-hopping-interval"]) then
			node["hop-interval"] = tonumber(kv["port-hopping-interval"])
		end
		local obfs_pw = kv["gecko-password"] or kv["salamander-password"]
		if obfs_pw and obfs_pw ~= "" then
			node.obfs = kv["gecko-password"] and "gecko" or "salamander"
			node["obfs-password"] = obfs_pw
		end
	elseif proto == "tuic-v5" or proto == "tuic" then
		node.type = "tuic"
		node.uuid = kv.uuid or pos_args[3]
		node.password = kv.password or pos_args[4]
		if not node.uuid or node.uuid == "" then
			if push_skip then push_skip(name, "TUIC v5 缺少 UUID") end
			return nil, false
		end
		node.tls = true
		if not node.alpn then node.alpn = { "h3" } end
	elseif proto == "anytls" then
		node.type = "anytls"
		node.password = kv.password or pos_args[3]
		if not node.password or node.password == "" then
			if push_skip then push_skip(name, "AnyTLS 缺少密码") end
			return nil, false
		end
		node.tls = true
	elseif proto == "snell" then
		node.type = "snell"
		node.psk = kv.psk or pos_args[3]
		if not node.psk or node.psk == "" then
			if push_skip then push_skip(name, "Snell 缺少 PSK 密钥") end
			return nil, false
		end
		node.version = tonumber(kv.version) or 4
		if kv.mode and kv.mode ~= "" and kv.mode ~= "default" then
			node.mode = kv.mode
		end
		if kv.obfs and kv.obfs ~= "" then
			node["obfs-opts"] = {
				mode = kv.obfs:lower(),
				host = kv["obfs-host"] or "cloudfront.net",
			}
		end
		if kv["udp-relay"] == nil then
			node.udp = (node.version >= 5)
		end
	elseif proto == "http" or proto == "https" or proto == "h2-connect" then
		node.type = (proto == "http") and "http" or "https"
		node.tls = (proto ~= "http") or _to_bool(kv.tls, false)
		node.username = kv.username or pos_args[3]
		node.password = kv.password or pos_args[4]
		if proto == "h2-connect" and not node.alpn then
			node.alpn = { "h2" }
		end
		if proto == "http" or (proto == "https" and kv["udp-relay"] == nil) then
			node.udp = false
		end
	elseif proto == "socks5" or proto == "socks5-tls" then
		node.type = "socks5"
		node.tls = (proto == "socks5-tls") or _to_bool(kv.tls, false)
		node.username = kv.username or pos_args[3]
		node.password = kv.password or pos_args[4]
	end

	return node, false
end

function parse_surge_surfboard_conf(raw, push_skip)
	local res = {
		proxies = {},
		panels = {},
		hosts = {},
		managed_url = nil,
		managed_interval_hours = nil,
	}
	if type(raw) ~= "string" or raw == "" then return res end
	local clean_raw = raw:gsub("^\239\187\191", "")

	-- Step 1: Collect [WireGuard <name>], [Panel], [Host], #!MANAGED-CONFIG, and [Proxy] raw lines
	local wg_sections = {}
	local raw_proxy_lines = {}
	local cur_section = nil
	local cur_wg = nil

	for line in clean_raw:gmatch("[^\r\n]+") do
		local trimmed = api.trim(line)
		if trimmed ~= "" then
			if trimmed:find("^#!MANAGED%-CONFIG%s+") then
				local mc_rest = trimmed:gsub("^#!MANAGED%-CONFIG%s+", "")
				local mc_u = mc_rest:match("^(https?://%S+)")
				if mc_u then res.managed_url = mc_u end
				local iv_sec = tonumber(mc_rest:match("interval%s*=%s*(%d+)"))
				if iv_sec and iv_sec >= 900 then
					local hrs = math.max(1, math.min(8760, math.floor(iv_sec / 3600 + 0.5)))
					res.managed_interval_hours = tostring(hrs)
				end
			elseif trimmed:find("^#!include%s+") then
				-- Intentionally do NOT auto-fetch nested #!include URLs on router (LAN SSRF defense)
				if push_skip then
					push_skip("#!include", "为防范路由器内网 SSRF 风险，已略过嵌套远程引用 URL 自动展开")
				end
			else
				local sec_hdr = trimmed:match("^%[([^%]]+)%]$")
				if sec_hdr then
					local sec_trim = api.trim(sec_hdr)
					local wg_name = sec_trim:match("^[Ww][Ii][Rr][Ee][Gg][Uu][Aa][Rr][Dd]%s+(.+)$")
					if wg_name and api.trim(wg_name) ~= "" then
						cur_section = "wireguard"
						local wn = api.trim(wg_name)
						cur_wg = {}
						wg_sections[wn] = cur_wg
						wg_sections[wn:lower()] = cur_wg
					else
						cur_section = sec_trim:lower()
						cur_wg = nil
					end
				elseif trimmed:sub(1, 1) ~= "#" and trimmed:sub(1, 1) ~= ";" and trimmed:sub(1, 2) ~= "//" then
					if cur_section == "wireguard" and cur_wg then
						local k, v = _split_surge_assignment(trimmed)
						if k and v then
							local kl = k:lower()
							local uv = _surge_unquote(v)
							if kl == "private-key" then cur_wg.private_key = uv
							elseif kl == "self-ip" then cur_wg.self_ip = uv
							elseif kl == "self-ip-v6" then cur_wg.self_ip_v6 = uv
							elseif kl == "mtu" then cur_wg.mtu = uv
							elseif kl == "peer" then
								local inner = uv:match("^%((.*)%)$") or uv
								for _, ptok in ipairs(_split_surge_csv_tokens(inner)) do
									local pk, pv = _parse_surge_kv_token(ptok)
									if pk == "public-key" then cur_wg.public_key = pv
									elseif pk == "preshared-key" then cur_wg.preshared_key = pv
									elseif pk == "keepalive" then cur_wg.keepalive = pv
									elseif pk == "endpoint" and pv then
										local h, p = split_endpoint_host_port(pv, 51820)
										cur_wg.server = h
										cur_wg.port = p
									end
								end
							end
						end
					elseif cur_section == "panel" then
						local pname, prhs = _split_surge_assignment(trimmed)
						if pname and prhs then
							local pkv = {}
							for _, ptok in ipairs(_split_surge_csv_tokens(prhs)) do
								local pk, pv = _parse_surge_kv_token(ptok)
								if pk then pkv[pk] = pv end
							end
							local ptitle = tostring(pkv.title or ""):gsub("[%c]", " "):gsub("%s+", " ")
							local pcontent = tostring(pkv.content or ""):gsub("\\n", " · "):gsub("[\r\n%c]+", " · "):gsub("%s+", " ")
							local pstyle = tostring(pkv.style or "info"):lower()
							if pstyle ~= "good" and pstyle ~= "info" and pstyle ~= "alert" and pstyle ~= "error" then
								pstyle = "info"
							end
							if ptitle ~= "" or pcontent ~= "" then
								res.panels[#res.panels + 1] = {
									name = pname:sub(1, 32),
									title = ptitle:sub(1, 64),
									content = pcontent:sub(1, 200),
									style = pstyle,
								}
							end
						end
					elseif cur_section == "host" then
						local hk, hv = _split_surge_assignment(trimmed)
						if hk and hv then
							local uv = _surge_unquote(hv)
							if not uv:lower():find("^server:") and api.datatypes.hostname(hk) and (api.datatypes.ipaddr(uv) or api.datatypes.hostname(uv)) then
								res.hosts[hk] = uv
							end
						end
					elseif cur_section == "proxy" or cur_section == nil then
						-- Supports both [Proxy] section and section-less Surge policy-path / pasted [Proxy] lines
						local pname, prhs = _split_surge_assignment(trimmed)
						if pname and prhs then
							raw_proxy_lines[#raw_proxy_lines + 1] = { name = pname, rhs = prhs }
						end
					end
				end
			end
		end
	end

	for _, pl in ipairs(raw_proxy_lines) do
		local cnode, _ = _parse_surge_proxy_line(pl.name, pl.rhs, wg_sections, push_skip)
		if cnode then
			res.proxies[#res.proxies + 1] = cnode
		end
	end

	-- Step 2: Two-pass cycle check on `underlying-proxy` (`dialer-proxy`) so cyclic chains never deadlock
	local by_name = {}
	for _, n in ipairs(res.proxies) do
		if n.name and n.name ~= "" then by_name[n.name] = n end
	end
	for _, n in ipairs(res.proxies) do
		local dp = n["dialer-proxy"]
		if dp and dp ~= "" then
			local seen = { [n.name] = true }
			local cur = dp
			local has_cycle = false
			local hops = 0
			while cur and cur ~= "" and hops < 16 do
				if seen[cur] then
					has_cycle = true
					break
				end
				seen[cur] = true
				local target_n = by_name[cur]
				cur = target_n and target_n["dialer-proxy"] or nil
				hops = hops + 1
			end
			if has_cycle then
				n["dialer-proxy"] = nil
				if push_skip then
					push_skip(n.name, "检测到 underlying-proxy 代理链环路，已自动解除前置嵌套")
				end
			end
		end
	end

	return res
end


function unwrap_subscription_payload(raw_text)
	if type(raw_text) ~= "string" then return "" end
	local s = api.trim(raw_text:gsub("^\239\187\191", ""))
	if s == "" then return "" end

	-- 1. Unwrap Markdown fenced code blocks: ```yaml ... ``` / ```json ... ``` / ``` ... ```
	if s:sub(1, 3) == "```" then
		local inner = s:match("^```[%w_%-%.]*[ \t]*\r?\n(.-)\r?\n[ \t]*```%s*$")
			or s:match("^```[ \t]*(.-)[ \t]*```%s*$")
		if inner and api.trim(inner) ~= "" then
			s = api.trim(inner:gsub("^\239\187\191", ""))
		end
	end

	-- 2. Unwrap whole-string JSON literal or outer quotes (e.g. "\"vmess://...\\nvless://...\"" or "'ss://...'")
	local q1, q2 = s:sub(1, 1), s:sub(-1)
	if #s >= 4 and q1 == '"' and q2 == '"' then
		local ok_qs, dec_qs = pcall(json.parse, s)
		if ok_qs and type(dec_qs) == "string" and api.trim(dec_qs) ~= "" then
			s = api.trim(dec_qs:gsub("^\239\187\191", ""))
		elseif not s:sub(2, -2):find('"', 1, true) then
			s = api.trim(s:sub(2, -2))
		end
	elseif #s >= 4 and q1 == "'" and q2 == "'" and not s:sub(2, -2):find("'", 1, true) then
		s = api.trim(s:sub(2, -2))
	end

	-- 3. Unwrap single-envelope JSON API wrappers {"data":"..."} / {"content":"..."} / {"result":"..."}
	-- STRICT GUARD: never unwrap if classify_json_config_table recognizes Sing-Box/Xray/SIP008 or Clash proxies!
	if s:sub(1, 1) == "{" then
		local ok_j, j_tbl = pcall(json.parse, s)
		if ok_j and type(j_tbl) == "table"
			and classify_json_config_table(j_tbl) == nil
			and type(j_tbl.proxies) ~= "table"
			and type(j_tbl["proxy-providers"]) ~= "table" then
			for _, wk in ipairs({ "data", "content", "result", "payload", "sub", "subscription" }) do
				local wv = j_tbl[wk]
				if type(wv) == "string" then
					local wt = api.trim(wv:gsub("^\239\187\191", ""))
					if wt ~= "" and (wt:find("://", 1, true) or wt:find("proxies:", 1, true) or wt:find('"outbounds"', 1, true) or (#wt >= 24 and wt:match("^[A-Za-z0-9%+/=%-_]+$"))) then
						return wt
					end
				elseif type(wv) == "table" and (classify_json_config_table(wv) ~= nil or type(wv.proxies) == "table") then
					local ok_re, re_str = pcall(json.stringify, wv)
					if ok_re and type(re_str) == "string" and re_str ~= "" then
						return re_str
					end
				end
			end
		end
	end

	return s
end

local function _redact_embedded_urls_in_msg(msg)
	local s = tostring(msg or "")
	s = s:gsub("(https?://[^/%s\"'<>]+)/[^%s\"'<>]*", "%1/…")
	return s
end

function extract_sub_provider_error_msg(body_head)
	if type(body_head) ~= "string" then return nil end
	local sample = api.trim(body_head:sub(1, 2048):gsub("^\239\187\191", ""))
	if sample == "" then return nil end
	local low = sample:lower()
	if low:find("<!doctype html", 1, true) or low:find("<html", 1, true) then
		return nil
	end

	local extracted = nil
	if sample:sub(1, 1) == "{" then
		local ok_j, j_tbl = pcall(json.parse, sample)
		if ok_j and type(j_tbl) == "table"
			and classify_json_config_table(j_tbl) == nil
			and type(j_tbl.proxies) ~= "table"
			and type(j_tbl["proxy-providers"]) ~= "table" then
			local is_err_env = (j_tbl.ret == 0 or j_tbl.ret == false or j_tbl.ok == false or j_tbl.success == false)
				or (tonumber(j_tbl.code) and tonumber(j_tbl.code) >= 400)
				or (type(j_tbl.status) == "string" and (j_tbl.status:lower() == "error" or j_tbl.status:lower() == "fail" or j_tbl.status:lower() == "failed"))
				or (j_tbl.error ~= nil)
			for _, mk in ipairs({ "msg", "message", "error", "err", "detail", "reason", "info" }) do
				if type(j_tbl[mk]) == "string" and api.trim(j_tbl[mk]) ~= "" then
					if is_err_env or mk == "error" or mk == "err" or (j_tbl.data == nil and j_tbl.result == nil) then
						extracted = api.trim(j_tbl[mk])
						break
					end
				end
			end
		end
	end

	if not extracted and not sample:find("://", 1, true) and not sample:find("proxies:", 1, true) and not sample:match("^[A-Za-z0-9%+/=%-_]+$") then
		local k, v = sample:match("^%s*([Ee][Rr][Rr][Oo][Rr]|[Mm][Ss][Gg]|[Mm][Ee][Ss][Ss][Aa][Gg][Ee])%s*:%s*([^\r\n]+)$")
		if k and v and api.trim(v) ~= "" then
			extracted = api.trim(v):gsub('^["\']', ''):gsub('["\']$', '')
		end
	end

	if not extracted or extracted == "" then return nil end
	extracted = extracted:gsub("<[^>]+>", ""):gsub("[%c]+", " ")
	extracted = api.trim(_redact_embedded_urls_in_msg(extracted))
	if extracted == "" then return nil end
	if #extracted > 140 then
		extracted = extracted:sub(1, 140) .. "…"
	end
	return extracted
end

local AWG_KEY_MAP = {
	jc = "jc", jmin = "jmin", jmax = "jmax",
	s1 = "s1", s2 = "s2", s3 = "s3", s4 = "s4",
	h1 = "h1", h2 = "h2", h3 = "h3", h4 = "h4",
	i1 = "i1", i2 = "i2", i3 = "i3", i4 = "i4", i5 = "i5",
}

function detect_wg_quick_format(raw)
	local s = tostring(raw or "")
	if s == "" then return false end
	local low = "\n" .. s:lower() .. "\n"
	if not low:find("[\r\n]%s*%[interface%]%s*[\r\n]") then return false end
	if not low:find("[\r\n]%s*%[peer%]%s*[\r\n]") then return false end
	if not low:find("[\r\n]%s*privatekey%s*=") then return false end
	if not low:find("[\r\n]%s*publickey%s*=") then return false end
	return true
end

local function normalize_wg_reserved_val(raw_res)
	local v = api.trim(tostring(raw_res or ""))
	if v == "" then return nil end
	local inner = v:match("^%[(.-)%]$") or v
	local nums = {}
	for n in inner:gmatch("%d+") do
		local iv = tonumber(n)
		if iv and iv >= 0 and iv <= 255 then
			nums[#nums + 1] = tostring(iv)
		end
	end
	if #nums == 3 and inner:match("^[%d%s,]+$") then
		return table.concat(nums, ",")
	end
	if v:match("^[A-Za-z0-9%+/=]+$") and #v <= 12 then
		return v
	end
	return nil
end

function parse_wg_quick_to_links(raw_text, default_remark, push_skip)
	local text = tostring(raw_text or ""):gsub("\r\n", "\n"):gsub("\r", "\n")
	local docs = {}
	local cur_doc = nil
	local cur_sec = ""
	local pending_comment_name = nil
	local pending_comment_reserved = nil

	local function flush_doc()
		if cur_doc and cur_doc.iface and #cur_doc.peers > 0 then
			docs[#docs + 1] = cur_doc
		end
		cur_doc = nil
	end

	for raw_ln in text:gmatch("[^\n]+") do
		local ln = api.trim(raw_ln)
		if ln == "" then
			-- skip empty
		elseif ln:sub(1, 1) == "#" or ln:sub(1, 1) == ";" then
			local cbody = api.trim(ln:sub(2))
			local cname = cbody:match("^[Nn]ame%s*[:=]%s*(.+)$")
				or cbody:match("^[Pp]rofile%s*[:=]%s*(.+)$")
				or cbody:match("^[Rr]emark[s]?%s*[:=]%s*(.+)$")
			if cname and api.trim(cname) ~= "" then
				if cur_doc and not cur_doc.name then
					cur_doc.name = api.trim(cname)
				else
					pending_comment_name = api.trim(cname)
				end
			end
			local cres = cbody:match("^[Rr]eserved%s*[:=]%s*(.+)$")
			if cres then
				local nres = normalize_wg_reserved_val(cres)
				if nres then
					if cur_doc and cur_doc.iface and not cur_doc.iface.reserved then
						cur_doc.iface.reserved = nres
					else
						pending_comment_reserved = nres
					end
				end
			end
		else
			local sec_hdr = ln:match("^%[([%w_%-]+)%]$")
			if sec_hdr then
				local slow = sec_hdr:lower()
				if slow == "interface" then
					flush_doc()
					cur_doc = {
						name = pending_comment_name,
						iface = { addresses = {}, awg = {}, reserved = pending_comment_reserved },
						peers = {},
					}
					pending_comment_name = nil
					pending_comment_reserved = nil
					cur_sec = "interface"
				elseif slow == "peer" then
					if not cur_doc then
						cur_doc = { iface = { addresses = {}, awg = {} }, peers = {} }
					end
					cur_doc.peers[#cur_doc.peers + 1] = {}
					cur_sec = "peer"
				else
					cur_sec = slow
				end
			elseif cur_doc then
				-- Strip inline trailing comment outside base64 keys (only after whitespace + #/;)
				local clean_kv = ln:gsub("%s+[#;].*$", "")
				local k, v = clean_kv:match("^([%w_%-]+)%s*=%s*(.+)$")
				if k and v then
					local klow = api.trim(k):lower()
					local val = api.trim(v):gsub("^['\"](.-)['\"]$", "%1")
					if cur_sec == "interface" then
						if klow == "privatekey" then
							cur_doc.iface.private_key = val
						elseif klow == "address" then
							for tok in val:gmatch("[^,%s]+") do
								local at = api.trim(tok)
								if at ~= "" then
									cur_doc.iface.addresses[#cur_doc.iface.addresses + 1] = at
								end
							end
						elseif klow == "mtu" then
							local mnum = tonumber(val)
							if mnum and mnum >= 576 and mnum <= 9000 then
								cur_doc.iface.mtu = tostring(math.floor(mnum))
							end
						elseif klow == "reserved" then
							cur_doc.iface.reserved = normalize_wg_reserved_val(val) or cur_doc.iface.reserved
						elseif AWG_KEY_MAP[klow] and val ~= "" then
							cur_doc.iface.awg[AWG_KEY_MAP[klow]] = val
						end
					elseif cur_sec == "peer" and #cur_doc.peers > 0 then
						local peer = cur_doc.peers[#cur_doc.peers]
						if klow == "publickey" then
							peer.public_key = val
						elseif klow == "presharedkey" then
							peer.preshared_key = val
						elseif klow == "endpoint" then
							peer.endpoint = val
						elseif klow == "persistentkeepalive" then
							local ka = tonumber(val)
							if ka and ka > 0 and ka <= 3600 then
								peer.keepalive = tostring(math.floor(ka))
							end
						elseif klow == "reserved" and not cur_doc.iface.reserved then
							cur_doc.iface.reserved = normalize_wg_reserved_val(val)
						end
					end
				end
			end
		end
	end
	flush_doc()

	local links = {}
	local total_peers = 0
	for _, d in ipairs(docs) do
		total_peers = total_peers + #d.peers
	end

	local peer_seq = 0
	for d_idx, doc in ipairs(docs) do
		local iface = doc.iface or {}
		local priv = api.trim(tostring(iface.private_key or ""))
		for p_idx, peer in ipairs(doc.peers or {}) do
			peer_seq = peer_seq + 1
			local pub = api.trim(tostring(peer.public_key or ""))
			local ep = api.trim(tostring(peer.endpoint or ""))
			local host, port = nil, nil
			if ep:sub(1, 1) == "[" then
				host, port = ep:match("^%[([^%]]+)%]:(%d+)$")
			else
				host, port = ep:match("^([^:]+):(%d+)$")
			end
			if priv == "" or pub == "" or not host or host == "" or not port then
				if type(push_skip) == "function" then
					push_skip(doc.name or ("WG-" .. tostring(peer_seq)), "WireGuard .conf 缺少 PrivateKey / PublicKey / Endpoint:Port")
				end
			else
				local addrs = (#iface.addresses > 0) and table.concat(iface.addresses, ",") or "172.16.0.2/32"
				local q = {
					"publicKey=" .. urlencode(pub),
					"address=" .. urlencode(addrs),
					"mtu=" .. urlencode(iface.mtu or "1420"),
				}
				if peer.preshared_key and peer.preshared_key ~= "" then
					q[#q + 1] = "presharedKey=" .. urlencode(peer.preshared_key)
				end
				if peer.keepalive and peer.keepalive ~= "" then
					q[#q + 1] = "persistent-keepalive=" .. urlencode(peer.keepalive)
				end
				if iface.reserved and iface.reserved ~= "" then
					q[#q + 1] = "reserved=" .. urlencode(iface.reserved)
				end
				local has_awg = false
				for _ in pairs(iface.awg or {}) do has_awg = true; break end
				if has_awg then
					q[#q + 1] = "awg=1"
					for _, ak in ipairs({ "jc", "jmin", "jmax", "s1", "s2", "s3", "s4", "h1", "h2", "h3", "h4", "i1", "i2", "i3", "i4", "i5" }) do
						if iface.awg[ak] and iface.awg[ak] ~= "" then
							q[#q + 1] = ak .. "=" .. urlencode(iface.awg[ak])
						end
					end
				end
				local base_rmk = api.trim(tostring(default_remark or ""))
				local rmk
				if base_rmk ~= "" and base_rmk ~= "default" then
					rmk = (total_peers > 1) and (base_rmk .. "-" .. tostring(peer_seq)) or base_rmk
				elseif doc.name and doc.name ~= "" then
					rmk = (#doc.peers > 1) and (doc.name .. "-" .. tostring(p_idx)) or doc.name
				else
					local is_warp = host:lower():find("cloudflareclient%.com") or (addrs:find("172%.16%.0%.2", 1, false) ~= nil)
					local prefix = is_warp and "WARP-" or "WireGuard-"
					rmk = prefix .. host .. ((total_peers > 1) and ("-" .. tostring(peer_seq)) or "")
				end
				local fmt_host = host:find(":", 1, true) and ("[" .. host .. "]") or host
				links[#links + 1] = string.format(
					"wireguard://%s@%s:%s?%s#%s",
					urlencode(priv), fmt_host, tostring(port), table.concat(q, "&"), urlencode(rmk)
				)
			end
		end
	end
	return links
end

function detect_structured_sub_format(raw)
	local trimmed = api.trim(tostring(raw or ""))
	local c1 = trimmed:sub(1, 1)
	if c1 == "{" or c1 == "[" then
		local ok_j, j_tbl = pcall(json.parse, trimmed)
		if ok_j and type(j_tbl) == "table" then
			local kind = classify_json_config_table(j_tbl)
			if kind and kind:find("^xray") then return "Xray JSON", kind, j_tbl
			elseif kind == "sip008" then return "SIP008 JSON", kind, j_tbl
			elseif kind and kind:find("^singbox") then return "Sing-Box JSON", kind, j_tbl
			end
		end
	end
	if detect_wg_quick_format(trimmed) then
		return "WireGuard .conf", "wg_quick_conf", { _raw_wg = trimmed }
	end
	if detect_surge_surfboard_format(trimmed) then
		return "Surge / Surfboard", "surge_conf", { _raw_surge = trimmed }
	end
	return nil, nil, nil
end

function parseClashNode(raw, remark, auto_dns, fetch_fn)
	if not raw then return "" end
	domain_redir = {}
	raw = unwrap_subscription_payload(raw)
	local trimmed = api.trim(raw)
	local json_kind = nil
	local data = nil

	local _, det_kind, det_tbl = detect_structured_sub_format(trimmed)
	if det_kind and det_tbl then
		json_kind = det_kind
		data = det_tbl
	end

	if not json_kind then
		if looks_like_share_uris(trimmed) then
			return raw
		end
		if not trimmed:find("[\r\n]") and not trimmed:find(":%s") then
			return raw
		end
		local ok, lyaml = pcall(require, "lyaml")
		if not ok then return raw end
		local parsed, y_tbl = pcall(lyaml.load, raw)
		if not parsed then
			api.log('    - 订阅转换 → YAML 解析失败：' .. tostring(remark or ""))
			return ""
		end
		if not y_tbl or type(y_tbl) ~= "table" then return raw end
		local y_kind = classify_json_config_table(y_tbl)
		if type(y_tbl.proxies) == "table" or type(y_tbl["proxy-providers"]) == "table" then
			data = y_tbl
		elseif y_kind then
			json_kind = y_kind
			data = y_tbl
		else
			return ""
		end
	end

	local skipped = {}
	local function push_skip(name, reason)
		skipped[#skipped + 1] = {
			name = tostring(name or ""),
			reason = tostring(reason or "格式不受支持"),
		}
	end

	local proxy_entries = {}
	if json_kind and json_kind:find("^xray") then
		api.log('    - 检测到原生 Xray JSON 配置/订阅，正在进行无损转换 ...')
		if json_kind == "xray_array" then
			for idx, item in ipairs(data) do
				for _, cnode in ipairs(extract_xray_config_entries(item, idx, push_skip)) do
					proxy_entries[#proxy_entries + 1] = cnode
				end
			end
		else
			for _, cnode in ipairs(extract_xray_config_entries(data, 1, push_skip)) do
				proxy_entries[#proxy_entries + 1] = cnode
			end
		end
	elseif json_kind == "sip008" then
		api.log('    - 检测到 SIP008 Shadowsocks JSON 订阅，正在进行转换 ...')
		for idx, sv in ipairs(data.servers or {}) do
			if type(sv) == "table" then
				proxy_entries[#proxy_entries + 1] = {
					type = "ss",
					name = (sv.remarks and sv.remarks ~= "") and sv.remarks or ("SS-" .. tostring(idx)),
					server = sv.server,
					port = tonumber(sv.server_port) or sv.server_port,
					password = sv.password,
					cipher = sv.method,
					plugin = (sv.plugin and sv.plugin ~= "") and sv.plugin or nil,
					["plugin-opts"] = (type(sv.plugin_opts) == "table") and sv.plugin_opts or nil,
					_raw_sip003_opts = (type(sv.plugin_opts) == "string" and sv.plugin_opts ~= "") and sv.plugin_opts or nil,
				}
			end
		end
	elseif json_kind == "wg_quick_conf" then
		api.log('    - 检测到标准 WireGuard / WARP .conf 配置文件，正在进行无损转换 ...')
		local wg_links = parse_wg_quick_to_links(data._raw_wg, remark, push_skip)
		return table.concat(wg_links, "\n"), {}, skipped
	elseif json_kind == "surge_conf" then
		api.log('    - 检测到 Surge / Surfboard 配置或节点列表，正在进行无损转换 ...')
		local s_res = parse_surge_surfboard_conf(data._raw_surge, push_skip)
		for hk, hv in pairs(s_res.hosts or {}) do
			domain_redir[hk] = hv
		end
		for _, pn in ipairs(s_res.proxies or {}) do
			proxy_entries[#proxy_entries + 1] = pn
		end
	elseif json_kind and json_kind:find("^singbox") then
		api.log('    - 检测到 Sing-Box JSON 订阅，正在进行转换 ...')
		local sb_configs = {}
		if json_kind == "singbox_array" then
			sb_configs = data
		elseif json_kind == "singbox_outbound_array" then
			sb_configs = { { outbounds = data } }
		elseif json_kind == "singbox_single_ob" then
			sb_configs = { { outbounds = { data } } }
		else
			sb_configs = { data }
		end
		for _, cfg in ipairs(sb_configs) do
			for _, list_k in ipairs({ "outbounds", "endpoints" }) do
				local function collect_sb_entry(ob)
					if type(ob) == "table" and tostring(ob.type or ""):lower() == "failover" and type(ob.outbounds) == "table" then
						for _, child_ob in ipairs(ob.outbounds) do
							if type(child_ob) == "table" then collect_sb_entry(child_ob) end
						end
						return
					end
					local cnode, is_builtin = convert_singbox_outbound_to_clash(ob)
					if cnode then
						proxy_entries[#proxy_entries + 1] = cnode
					elseif not is_builtin and type(ob) == "table" then
						push_skip(ob.tag or ob.type or "unknown", "不支持的协议 (" .. tostring(ob.type or "unknown") .. ")")
					end
				end
				for _, ob in ipairs(type(cfg[list_k]) == "table" and cfg[list_k] or {}) do
					collect_sb_entry(ob)
				end
			end
		end
	else
		api.log('    - 检测到 Clash 订阅，正在进行转换 ...')
		for k, v in pairs(type(data.hosts) == "table" and data.hosts or {}) do
			if type(k) == "string" and type(v) == "string" then
				if api.datatypes.hostname(k) and api.datatypes.hostname(v) then
					domain_redir[k] = v
				end
			end
		end
		if type(data.proxies) == "table" then
			for _, pn in ipairs(data.proxies) do
				proxy_entries[#proxy_entries + 1] = pn
			end
		end
	end

	local extra_provider_links = {}
	if not json_kind and type(data["proxy-providers"]) == "table" and type(fetch_fn) == "function" then
		local pkeys = {}
		for pk, pv in pairs(data["proxy-providers"]) do
			if type(pv) == "table" and type(pv.url) == "string" and pv.url:lower():find("^https?://") then
				pkeys[#pkeys + 1] = tostring(pk)
			end
		end
		table.sort(pkeys)
		local max_prov = 20
		for idx, pk in ipairs(pkeys) do
			if idx > max_prov then
				push_skip("proxy-providers", string.format("外部节点源超过 %d 个上限，其余已略过", max_prov))
				break
			end
			local pv = data["proxy-providers"][pk]
			local p_url = api.trim(pv.url)
			local p_flt = (type(pv.filter) == "string" and pv.filter ~= "") and pv.filter or nil
			local p_exf = (type(pv["exclude-filter"]) == "string" and pv["exclude-filter"] ~= "") and pv["exclude-filter"] or nil
			local p_body, p_err = fetch_fn(p_url, pk)
			if not p_body or api.trim(p_body) == "" then
				push_skip("provider:" .. pk, "外部节点源拉取失败" .. (p_err and (" (" .. tostring(p_err) .. ")") or ""))
			else
				local pt = api.trim(p_body)
				local p_links_str, _, p_skips = parseClashNode(pt, pk, false, nil)
				if p_links_str and p_links_str ~= "" and p_links_str ~= pt then
					for line in p_links_str:gmatch("[^\r\n]+") do
						local frag_name = api.UrlDecode(line:match("#(.*)$") or "")
						local keep = true
						if p_flt and not match_clash_regex_filter(frag_name, p_flt) then keep = false end
						if keep and p_exf and match_clash_regex_filter(frag_name, p_exf) then keep = false end
						if keep then
							extra_provider_links[#extra_provider_links + 1] = line
						end
					end
					for _, sk in ipairs(p_skips or {}) do
						skipped[#skipped + 1] = sk
					end
				else
					local decoded = pt
					if not pt:find("://") then
						local ok_b, b_dec = pcall(api.base64Decode, pt)
						if ok_b and b_dec and b_dec:find("://") then
							decoded = b_dec
						end
					end
					local found_uri = 0
					for line in decoded:gmatch("[^\r\n]+") do
						local ln = api.trim(line)
						if ln ~= "" and ln:find("://") then
							local frag_name = api.UrlDecode(ln:match("#(.*)$") or "")
							if ln:lower():find("^vmess://") and frag_name == "" then
								local ok_vj, vj = pcall(json.parse, api.base64Decode(ln:sub(9)) or "")
								if ok_vj and type(vj) == "table" and vj.ps then frag_name = tostring(vj.ps) end
							end
							local keep = true
							if p_flt and not match_clash_regex_filter(frag_name, p_flt) then keep = false end
							if keep and p_exf and match_clash_regex_filter(frag_name, p_exf) then keep = false end
							if keep then
								extra_provider_links[#extra_provider_links + 1] = ln
							end
							found_uri = found_uri + 1
						end
					end
					if found_uri == 0 then
						push_skip("provider:" .. pk, "外部节点源未包含可识别节点")
					end
				end
			end
		end
	end

	local links, nodes = {}, {}
	for _, node in ipairs(proxy_entries) do
		local n_name = type(node) == "table" and (node.name or node.type) or ""
		local converted, err, link = pcall(encode_node, node)
		if not converted then
			api.log('订阅转换 → 丢弃节点：' .. tostring(n_name) .. '，转换失败，已跳过。')
			push_skip(n_name, "参数转换异常")
		elseif err == 1 and link then
			api.log(link)
			local r_txt = tostring(link):match("，([^，]+)$") or "节点参数不完整"
			push_skip(n_name, r_txt:gsub("。$", ""))
		elseif link then
			table.insert(links, link)
			table.insert(nodes, node)
		else
			push_skip(n_name, "不支持的协议 (" .. tostring(type(node) == "table" and node.type or "unknown") .. ")")
		end
	end

	for _, pl in ipairs(extra_provider_links) do
		links[#links + 1] = pl
	end

	local resolver = nil
	if #links > 0 and auto_dns then
		if json_kind and json_kind:find("^xray") then
			resolver = extract_xray_sub_dns(data)
		elseif json_kind and json_kind:find("^singbox") then
			resolver = extract_singbox_sub_dns(data)
		elseif not json_kind then
			resolver = extract_clash_dns(data, nodes)
		end
	end
	return #links > 0 and table.concat(links, "\n") or "", resolver, skipped
end

function parse_clash_sub_info(headers)
	if type(headers) ~= "string" or headers == "" then return nil end
	local userinfo = nil
	for line in headers:gmatch("[^\r\n]+") do
		local k, v = line:match("^%s*([^:]+):%s*(.-)%s*$")
		if k and v and v ~= "" and k:lower() == "subscription-userinfo" then
			userinfo = v
		end
	end
	if not userinfo then return nil end

	local upload = math.floor(tonumber(userinfo:match("upload%s*=%s*(%d+%.?%d*)")) or 0)
	local download = math.floor(tonumber(userinfo:match("download%s*=%s*(%d+%.?%d*)")) or 0)
	local total = math.floor(tonumber(userinfo:match("total%s*=%s*(%d+%.?%d*)")) or 0)
	local expire_num = tonumber(userinfo:match("expire%s*=%s*(%d+%.?%d*)"))
	local expire = expire_num and math.floor(expire_num) or nil
	if expire and expire >= 100000000000 then
		expire = math.floor(expire / 1000)
	end
	local remain = total - (upload + download)
	if remain < 0 then remain = 0 end

	local function format_size(bytes)
		local units = { "B", "KB", "MB", "GB", "TB", "PB" }
		local i = 1
		while bytes >= 1024 and i < #units do
			bytes = bytes / 1024
			i = i + 1
		end
		if bytes >= 100 then
			return string.format("%.0f%s", bytes, units[i])
		elseif bytes >= 10 then
			return string.format("%.1f%s", bytes, units[i])
		else
			return string.format("%.2f%s", bytes, units[i])
		end
	end

	local has_total = userinfo:find("total%s*=") ~= nil
	local is_unlimited = (not has_total) or (total <= 0) or (total >= 1099511627776000)
	local used = upload + download
	local rem_traffic = is_unlimited and "∞" or format_size(remain)
	local used_traffic = format_size(used)
	local total_traffic = is_unlimited and "∞" or format_size(total)
	local used_pct = nil
	if not is_unlimited and total > 0 then
		local pct = math.floor((used * 100) / total + 0.5)
		if pct < 0 then pct = 0 elseif pct > 100 then pct = 100 end
		used_pct = tostring(pct)
	end

	local expired_date
	local expire_ts = nil
	-- Guard against relative durations (e.g. expire=7 -> 1970-01-01 false expired alert) and overflow sentinels
	if expire and expire >= 1000000000 and expire <= 92233720368 then
		local ok_t, t = pcall(os.date, "*t", expire)
		if ok_t and type(t) == "table" and t.year and t.year >= 2001 and t.year < 2100 then
			expired_date = string.format("%04d-%02d-%02d", t.year, t.month, t.day)
			expire_ts = tostring(expire)
		else
			expired_date = "长期有效"
		end
	else
		expired_date = "长期有效"
	end

	return {
		rem_traffic = rem_traffic,
		used_traffic = used_traffic,
		total_traffic = total_traffic,
		used_pct = used_pct,
		expire_ts = expire_ts,
		expired_date = expired_date
	}
end


-- [[ r52 Top 2A: Hiddify Standard Subscription Headers + Inline Comment Headers + 3-Stage Download Failure Attribution ]]
local function _pct_decode_utf8(s)
	return (tostring(s or ""):gsub("%%(%x%x)", function(h)
		return string.char(tonumber(h, 16))
	end))
end

local function _safe_b64_decode_padded(raw_s, b64_fn)
	if type(raw_s) ~= "string" then return "" end
	local s = raw_s:gsub("^%s+", ""):gsub("%s+$", ""):gsub("%-", "+"):gsub("_", "/")
	if s == "" then return "" end
	local rem = #s % 4
	if rem == 2 then s = s .. "==" elseif rem == 3 then s = s .. "=" end
	local ok, dec = pcall(b64_fn, s)
	if ok and type(dec) == "string" then
		return (dec:gsub("^%s+", ""):gsub("%s+$", ""))
	end
	return ""
end

local function _sanitize_safe_http_url(u)
	if type(u) ~= "string" then return nil end
	local s = u:gsub("^%s+", ""):gsub("%s+$", "")
	if s == "" or #s > 512 then return nil end
	if not s:lower():match("^https?://") then return nil end
	if s:find("[\"'<>%s%z]") then return nil end
	return s
end

local _SUB_FILE_EXTS = { yaml = true, yml = true, json = true, txt = true, conf = true, sub = true }
local function _strip_sub_file_ext(name)
	if type(name) ~= "string" or name == "" then return "" end
	local base, ext = name:match("^(.+)%.([A-Za-z0-9]+)$")
	if base and ext and _SUB_FILE_EXTS[ext:lower()] then
		return base
	end
	return name
end

function parse_content_disposition_filename(hdr_val)
	if type(hdr_val) ~= "string" or hdr_val == "" then return "" end
	local ext_raw = hdr_val:match("[Ff][Ii][Ll][Ee][Nn][Aa][Mm][Ee]%*%s*=%s*[^']*''([^;%s]+)")
		or hdr_val:match("[Ff][Ii][Ll][Ee][Nn][Aa][Mm][Ee]%*%s*=%s*([^;%s]+)")
	if ext_raw and ext_raw ~= "" then
		ext_raw = ext_raw:gsub('^"', ''):gsub('"$', '')
		local dec = _strip_sub_file_ext(_pct_decode_utf8(ext_raw))
		if dec ~= "" then return dec end
	end
	local q_name = hdr_val:match('[Ff][Ii][Ll][Ee][Nn][Aa][Mm][Ee]%s*=%s*"([^"]+)"')
		or hdr_val:match("[Ff][Ii][Ll][Ee][Nn][Aa][Mm][Ee]%s*=%s*([^;%s]+)")
	if q_name and q_name ~= "" then
		return _strip_sub_file_ext(q_name)
	end
	return ""
end

function parse_hiddify_sub_metadata(headers_str, raw_body, b64_fn)
	local hmap = {}
	if type(headers_str) == "string" and headers_str ~= "" then
		for line in headers_str:gmatch("[^\r\n]+") do
			local k, v = line:match("^%s*([^:%s]+)%s*:%s*(.-)%s*$")
			if k and v and v ~= "" then
				hmap[k:lower()] = v
			end
		end
	end

	-- Also inspect first 10 lines of raw or base64-decoded content for `#key: value` or `//key: value`
	if type(raw_body) == "string" and raw_body ~= "" then
		local sample = raw_body:sub(1, 16384):gsub("^\239\187\191", "")
		if not sample:find("://", 1, true) and not sample:find("\n", 1, true) and type(b64_fn) == "function" then
			local dec = _safe_b64_decode_padded(sample:sub(1, 4096), b64_fn)
			if dec ~= "" and (dec:find("#", 1, true) or dec:find("//", 1, true)) then
				sample = dec
			end
		elseif type(b64_fn) == "function" and not sample:find("^%s*[#/{]") and not sample:find("proxies:", 1, true) then
			local first_chunk = sample:match("^([A-Za-z0-9%+/=%-_]+)")
			if first_chunk and #first_chunk >= 32 then
				local dec = _safe_b64_decode_padded(first_chunk:sub(1, 4096), b64_fn)
				if dec ~= "" and (dec:find("#", 1, true) or dec:find("//", 1, true)) then
					sample = dec
				end
			end
		end
		local lcnt = 0
		for line in sample:gmatch("[^\r\n]+") do
			lcnt = lcnt + 1
			if lcnt > 10 then break end
			local trimmed = line:gsub("^%s+", "")
			if trimmed:sub(1, 1) == "#" or trimmed:sub(1, 2) == "//" then
				local k, v = trimmed:gsub("^#+", ""):gsub("^//+", ""):match("^%s*([%w%-_]+)%s*:%s*(.-)%s*$")
				if k and v and v ~= "" then
					local kl = k:lower()
					if not hmap[kl] then
						hmap[kl] = v
					end
				end
			end
		end
	end

	local title = ""
	local raw_pt = hmap["profile-title"]
	if raw_pt and raw_pt ~= "" then
		if raw_pt:lower():sub(1, 7) == "base64:" and type(b64_fn) == "function" then
			title = _safe_b64_decode_padded(raw_pt:sub(8), b64_fn)
		else
			title = raw_pt:gsub("^%s+", ""):gsub("%s+$", "")
		end
	end
	if title == "" and hmap["content-disposition"] then
		title = parse_content_disposition_filename(hmap["content-disposition"])
	end
	-- Strip dangerous control chars and cap title length
	title = title:gsub("[%c]", ""):gsub("^%s+", ""):gsub("%s+$", ""):sub(1, 48)

	local interval_h = tonumber((hmap["profile-update-interval"] or ""):match("^(%d+)$"))
	if interval_h and (interval_h < 1 or interval_h > 8760) then
		interval_h = nil
	end

	local panel_notice = nil
	if type(raw_body) == "string" and raw_body ~= "" and detect_surge_surfboard_format(raw_body) then
		local s_meta = parse_surge_surfboard_conf(raw_body, nil)
		if not interval_h and s_meta.managed_interval_hours then
			interval_h = tonumber(s_meta.managed_interval_hours)
		end
		if s_meta.panels and #s_meta.panels > 0 then
			local p1 = s_meta.panels[1]
			local p_txt = (p1.title ~= "" and p1.content ~= "") and (p1.title .. ": " .. p1.content) or (p1.title ~= "" and p1.title or p1.content)
			if p_txt ~= "" then
				panel_notice = { title = p1.title, content = p1.content, text = p_txt:sub(1, 240), style = p1.style or "info" }
			end
		end
	end
	return {
		title = (title ~= "") and title or nil,
		update_interval = interval_h and tostring(interval_h) or nil,
		web_page_url = _sanitize_safe_http_url(hmap["profile-web-page-url"]),
		support_url = _sanitize_safe_http_url(hmap["support-url"]),
		inline_userinfo = hmap["subscription-userinfo"],
		panel_notice = panel_notice,
	}
end

-- Classify subscription download/parse failure into 3 human-actionable stages:
-- stage 0: Local device/network offline
-- stage 1: Network path blocked/polluted (DNS / TLS / Reset / Timeout) -> offer 1-click "Switch to Proxy & Retry"
-- stage 2: Provider server rejected / expired / broken (401/403/404/429/5xx/HTML challenge)
function classify_sub_download_failure(curl_rc, http_code, body_head, access_mode)
	local rc = tonumber(curl_rc) or 0
	local hc = tonumber(http_code) or 0
	local head = tostring(body_head or ""):sub(1, 512):lower()
	local is_html = head:find("<!doctype html", 1, true) ~= nil or head:find("<html", 1, true) ~= nil

	if hc >= 500 then
		return {
			stage = 2, code = "HTTP_" .. tostring(hc), may_pass = true,
			title = "机场订阅服务器内部故障 (HTTP " .. tostring(hc) .. ")",
			why = "请求已送达机场面板，但对方服务器本身宕机或报错。",
			tip = "无需修改路由器配置，请稍后再试或查看机场官方公告。",
		}
	elseif hc == 404 or hc == 410 then
		return {
			stage = 2, code = "HTTP_" .. tostring(hc), may_pass = false,
			title = "订阅地址不存在或已作废 (HTTP " .. tostring(hc) .. ")",
			why = "机场服务器明确返回该订阅路径不存在。",
			tip = "请登录机场官网重新复制最新订阅链接并替换。",
		}
	elseif hc == 401 or hc == 403 then
		local pmsg = extract_sub_provider_error_msg(body_head)
		return {
			stage = 2, code = "HTTP_" .. tostring(hc), may_pass = false,
			provider_msg = pmsg,
			title = pmsg and ("机场拒绝拉取 (HTTP " .. tostring(hc) .. ")：" .. pmsg) or ("订阅令牌被拒绝或套餐已过期 (HTTP " .. tostring(hc) .. ")"),
			why = pmsg and ("机场面板明确返回原因：「" .. pmsg .. "」。") or "机场服务器拒绝了此次拉取（常见于套餐到期、流量耗尽或被重置订阅 Token / WAF 拦截）。",
			tip = "请检查机场套餐状态或在官网重置并更新订阅链接。",
		}
	elseif hc == 429 then
		return {
			stage = 2, code = "HTTP_429", may_pass = true,
			title = "拉取过于频繁触发机场限流 (HTTP 429)",
			why = "短时间内多次请求被机场防火墙临时限速。",
			tip = "请等待几分钟后再更新，并适当调大定时更新间隔。",
		}
	elseif is_html then
		return {
			stage = 2, code = "HTML_CHALLENGE", may_pass = false,
			title = "返回了网页而非订阅配置（疑似 Cloudflare 盾或登录页）",
			why = "服务器返回了 HTML 网页内容而非节点列表，可能是人机验证盾拦截或链接填成了官网首页。",
			tip = (access_mode ~= "proxy") and "可尝试切换为【通过代理拉取】，或核对是否为专用订阅链接。" or "请确认填入的是机场 API 订阅链接而非网页登录地址。",
			can_proxy_retry = (access_mode ~= "proxy"),
		}
	elseif rc == 6 then
		return {
			stage = 1, code = "DNS_NOT_FOUND", may_pass = false,
			title = "订阅域名无法解析 (DNS 污染或拼写错误)",
			why = "本地 DNS 未能解析订阅服务器域名，常见于订阅域名被运营商 DNS 污染。",
			tip = "建议切换为【通过代理更新】让远程加密 DNS 解析该订阅域名。",
			can_proxy_retry = (access_mode ~= "proxy"),
		}
	elseif rc == 35 or rc == 51 or rc == 58 or rc == 60 then
		return {
			stage = 1, code = (rc == 60 or rc == 51) and "TLS_CERT" or "TLS_FAILED", may_pass = (rc == 35),
			title = "TLS 加密握手被阻断或证书异常",
			why = "与订阅服务器建立 HTTPS 握手时被中途阻断（常见于 SNI 阻断）或对方证书过期。",
			tip = "若当前已有可用节点，建议一键切换【通过代理更新】绕过阻断。",
			can_proxy_retry = (access_mode ~= "proxy"),
		}
	elseif rc == 52 or rc == 56 then
		return {
			stage = 1, code = "CONN_RESET", may_pass = true,
			title = "连接被中途重置 (TCP RST 阻断)",
			why = "连接订阅服务器过程中被中间网络防火墙主动重置切断。",
			tip = "建议一键切换为【通过代理更新】经由现有代理通道拉取。",
			can_proxy_retry = (access_mode ~= "proxy"),
		}
	elseif rc == 28 then
		return {
			stage = 1, code = "NET_TIMEOUT", may_pass = true,
			title = "连接订阅服务器超时无响应",
			why = (access_mode == "proxy") and "经当前代理通道拉取订阅超时（可能当前代理节点已失效或机场更换了入口）。" or "直连订阅服务器丢包超时（可能被墙阻断或机场订阅节点离线）。",
			tip = (access_mode == "proxy") and "若所有节点均不可用，可点击【本次临时直连重试】应急拉取新节点（不会更改代理策略）。" or "若主代理正在运行，可一键切换【通过代理更新】重试。",
			can_proxy_retry = (access_mode ~= "proxy"),
			can_direct_retry = (access_mode == "proxy"),
		}
	elseif rc == 7 then
		if access_mode == "proxy" then
			return {
				stage = 0, code = "LOCAL_PROXY_OFF", may_pass = false,
				title = "本地代理端口未就绪，无法经代理更新",
				why = "该订阅设为【通过代理更新】，但当前主代理未运行或已断连。",
				tip = "可先启动可用节点，或点击下方【本次临时直连重试】应急拉取（不会更改已保存的代理更新策略）。",
				can_direct_retry = true,
			}
		end
		return {
			stage = 0, code = "CONN_REFUSED", may_pass = false,
			title = "网络不可达或目标端口拒绝连接",
			why = "路由器物理网络未就绪或订阅服务器端口已关闭。",
			tip = "请检查路由器 WAN 联网状态及订阅端口号。",
		}
	elseif hc == 200 then
		local pmsg = extract_sub_provider_error_msg(body_head)
		if pmsg then
			return {
				stage = 2, code = "PROVIDER_MSG", may_pass = false,
				provider_msg = pmsg,
				title = "机场面板返回提示：" .. pmsg,
				why = "订阅接口返回 HTTP 200，但正文为机场业务报错而非节点列表：「" .. pmsg .. "」。",
				tip = "请根据上述机场提示检查套餐到期时间、剩余流量、IP 限制或重置订阅链接。",
			}
		end
		return {
			stage = 2, code = "EMPTY_NODES", may_pass = false,
			title = "订阅下载成功但未解析出任何可用节点",
			why = "订阅内容为空，或全部节点均被当前关键词过滤规则剔除。",
			tip = "请检查订阅全局关键词过滤黑/白名单，或在浏览器核对订阅内容。",
		}
	end

	return {
		stage = 1, code = (hc > 0) and ("HTTP_" .. tostring(hc)) or ("CURL_" .. tostring(rc)), may_pass = true,
		title = "订阅拉取异常 (" .. ((hc > 0) and ("HTTP " .. tostring(hc)) or ("错误码 " .. tostring(rc))) .. ")",
		why = "拉取订阅时在网络链路或远端出现异常。",
		tip = (access_mode == "proxy") and "当前代理拉取异常，可尝试【本次临时直连重试】或检查订阅链接。" or "可尝试一键切换【通过代理更新】或检查订阅链接有效性。",
		can_proxy_retry = (access_mode ~= "proxy"),
		can_direct_retry = (access_mode == "proxy"),
	}
end

