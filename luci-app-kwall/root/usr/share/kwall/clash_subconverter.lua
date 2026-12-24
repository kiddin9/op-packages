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
	local extra = {}
	local fields = {
		headers = "headers", ["x-padding-bytes"] = "xPaddingBytes",
		["no-grpc-header"] = "noGRPCHeader", ["x-padding-obfs-mode"] = "xPaddingObfsMode",
		["x-padding-key"] = "xPaddingKey", ["x-padding-header"] = "xPaddingHeader",
		["x-padding-placement"] = "xPaddingPlacement", ["x-padding-method"] = "xPaddingMethod",
		["uplink-http-method"] = "uplinkHTTPMethod", ["session-placement"] = "sessionIDPlacement",
		["session-key"] = "sessionIDKey", ["session-table"] = "sessionIDTable",
		["session-length"] = "sessionIDLength", ["seq-placement"] = "seqPlacement", ["seq-key"] = "seqKey",
		["uplink-data-placement"] = "uplinkDataPlacement", ["uplink-data-key"] = "uplinkDataKey",
		["uplink-chunk-size"] = "uplinkChunkSize", ["sc-max-each-post-bytes"] = "scMaxEachPostBytes",
		["sc-min-posts-interval-ms"] = "scMinPostsIntervalMs"
	}
	for source, target in pairs(fields) do extra[target] = opts[source] end
	-- jsonc treats empty tables as arrays and repeated table references as null.
	if type(extra.headers) == "table" then
		extra.headers = next(extra.headers) and inherit(extra.headers) or nil
	end
	local reuse = opts["reuse-settings"]
	if reuse then
		local xmux = {}
		local ranges = {
			["max-concurrency"] = "maxConcurrency", ["max-connections"] = "maxConnections",
			["c-max-reuse-times"] = "cMaxReuseTimes", ["h-max-request-times"] = "hMaxRequestTimes",
			["h-max-reusable-secs"] = "hMaxReusableSecs"
		}
		for source, target in pairs(ranges) do
			local value = reuse[source]
			if value ~= nil then xmux[target] = tonumber(value) or value end
		end
		xmux.hKeepAlivePeriod = tonumber(reuse["h-keep-alive-period"])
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
		o.tls.pqv = node["reality-opts"]["support-x25519mlkem768"] and "1" or node["reality-opts"]["mldsa65-verify"]
	elseif node.tls then
		o.tls.security = "tls"
	end

	o.tls.sni = node.servername or node.sni
	o.tls.fp = node["client-fingerprint"]
	o.tls.pcs = node.fingerprint
	o.tls.vcn = node["name-cert-verify"]
	o.tls.insecure = node["skip-cert-verify"] == true

	o.tls.alpn = build_alpn(node.alpn)

	o.tls.ech = build_ech(node)

	-- ===== transport =====
	o.transport = {}
	local net = node.network or "tcp"
	o.transport.type = net

	local function get_first(v)
		if type(v) == "table" then return v[1] end
		return v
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
			o.transport.host = opts.headers and opts.headers.Host
			if opts["v2ray-http-upgrade"] == true then o.transport.type = "httpupgrade" end
		end

	elseif net == "grpc" then
		local opts = node["grpc-opts"]
		if opts then
			o.transport.serviceName = opts["grpc-service-name"]
		end

	elseif net == "http" then
		-- Use TCP + HTTP camouflage so each core selects its matching transport.
		o.transport.type = "tcp"
		o.transport.headerType = "http"
		o.transport.host = node.server
		o.transport.path = "/"
		local opts = node["http-opts"]
		if opts then
			-- Clash http-opts carries the camouflage Host under headers.Host
			-- (a list), like ws-opts; opts.host is not standard for http.
			o.transport.host = get_first(opts.host) or (opts.headers and get_first(opts.headers.Host)) or o.transport.host
			o.transport.path = get_first(opts.path) or o.transport.path
		end

	elseif net == "h2" then
		local opts = node["h2-opts"]
		if opts then
			o.transport.host = get_first(opts.host)
			o.transport.path = opts.path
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

	if type(node.flow) == "string" and node.flow:sub(1, 5) == "xtls-" then add_param(p, "flow", node.flow) end
	add_param(p, "encryption", node.encryption)

	-- TLS
	add_param(p, "security", o.tls.security)
	add_param(p, "pbk", o.tls.pbk)
	add_param(p, "sid", o.tls.sid)
	add_param(p, "spx", o.tls.spx)
	add_param(p, "pqv", o.tls.pqv)
	add_param(p, "sni", o.tls.sni)
	add_param(p, "fp", o.tls.fp)
	add_param(p, "alpn", o.tls.alpn)
	add_param(p, "ech", o.tls.ech)
	add_param(p, "pcs", o.tls.pcs)
	add_param(p, "vcn", o.tls.vcn)
	add_param(p, "allowInsecure", o.tls.insecure)

	-- transport
	add_param(p, "type", o.transport.type)
	add_param(p, "headerType", o.transport.headerType)
	add_param(p, "host", o.transport.host)
	add_param(p, "path", o.transport.path)
	add_param(p, "serviceName", o.transport.serviceName)
	add_param(p, "mode", o.transport.mode)
	add_param(p, "extra", o.transport.extra)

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
	add_param(p, "sni", o.tls.sni)
	add_param(p, "fp", o.tls.fp)
	add_param(p, "alpn", o.tls.alpn)
	add_param(p, "ech", o.tls.ech)
	add_param(p, "pcs", o.tls.pcs)
	add_param(p, "vcn", o.tls.vcn)
	add_param(p, "allowInsecure", o.tls.insecure)
	add_param(p, "type", o.transport.type)
	add_param(p, "headerType", o.transport.headerType)
	add_param(p, "host", o.transport.host)
	add_param(p, "path", o.transport.path)
	add_param(p, "serviceName", o.transport.serviceName)
	add_param(p, "mode", o.transport.mode)
	add_param(p, "extra", o.transport.extra)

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
		path = urlencode(o.transport.path or ""),
		tls = o.tls.security == "tls" and "tls" or "",
		sni = o.tls.sni,
		alpn = o.tls.alpn,
		fp = o.tls.fp,
		ech = o.tls.ech,
		pcs = o.tls.pcs,
		vcn = o.tls.vcn,
		insecure = o.tls.insecure and "1" or "0",
		tfo = node.tfo and "1" or "0",
		mode = o.transport.mode,
		extra = o.transport.extra,
	}

	if o.transport.type == "grpc" then
		obj.path = urlencode(o.transport.serviceName or "")
	end

	return 0, "vmess://" .. base64(json.stringify(obj))
end

-- SS
local function encode_ss(node)
	local ss_method = {
		["none"]=1, ["aes-128-gcm"]=1, ["aes-192-gcm"]=1, ["aes-256-gcm"]=1, ["chacha20-ietf-poly1305"]=1, ["xchacha20-ietf-poly1305"]=1, ["2022-blake3-aes-128-gcm"]=1, ["2022-blake3-aes-256-gcm"]=1, ["2022-blake3-chacha20-poly1305"]=1,
		["aes-128-ctr"]=1, ["aes-192-ctr"]=1, ["aes-256-ctr"]=1, ["aes-128-cfb"]=1, ["aes-192-cfb"]=1, ["aes-256-cfb"]=1, ["rc4-md5"]=1, ["chacha20-ietf"]=1, ["xchacha20"]=1,
	}
	if not ss_method[node.cipher or ""] then
		return 1, "订阅转换 → 丢弃 SS 节点：" .. (node.name or "") .. "，因 Core 不支持 " .. (node.cipher or "") .. " 加密方式"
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
		add_param(p, "mode", o.transport.mode)
		add_param(p, "extra", o.transport.extra)
		add_param(p, "security", o.tls.security)
		add_param(p, "pbk", o.tls.pbk)
		add_param(p, "sid", o.tls.sid)
		add_param(p, "spx", o.tls.spx)
		add_param(p, "pqv", o.tls.pqv)
		add_param(p, "sni", o.tls.sni)
		add_param(p, "fp", o.tls.fp)
		add_param(p, "alpn", o.tls.alpn)
		add_param(p, "ech", o.tls.ech)
		add_param(p, "pcs", o.tls.pcs)
		add_param(p, "vcn", o.tls.vcn)
		add_param(p, "allowInsecure", o.tls.insecure)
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
	add_param(p, "sni", o.tls.sni)
	add_param(p, "alpn", o.tls.alpn)
	add_param(p, "fp", o.tls.fp)
	add_param(p, "ech", o.tls.ech)
	add_param(p, "pcs", o.tls.pcs)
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
	if obfs.mode and obfs.mode ~= "http" and obfs.mode ~= "none" then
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

-- WireGuard
local function encode_wireguard(node)
	if node["amnezia-wg-option"] then
		return 1, "订阅转换 → 丢弃 WireGuard 节点：" .. node.name .. "，当前 Core 不支持 AmneziaWG。"
	end
	local link = "wireguard://" .. urlencode(node["private-key"]) .. "@" .. host_format(node.server) .. ":" .. node.port
	local p = {}

	add_param(p, "publickey", node["public-key"])
	add_param(p, "presharedkey", node["pre-shared-key"])
	add_param(p, "address", build_local_address(node))
	add_param(p, "reserved", type(node.reserved) == "table" and table.concat(node.reserved, ",") or node.reserved)
	add_param(p, "mtu", tonumber(node.mtu) ~= 0 and node.mtu or 1408)
	add_param(p, "persistent-keepalive", node["persistent-keepalive"])

	if #p > 0 then
		link = link .. "?" .. table.concat(p, "&")
	end

	return 0, link .. "#" .. urlencode(node.name or "")
end

-- MASQUE
local function encode_masque(node)
	if node.network == "h3-l4proxy" then
		return 1, "订阅转换 → 丢弃 MASQUE 节点：" .. node.name .. "，当前 Core 不支持 h3-l4proxy 传输。"
	end
	local link = "masque://" .. urlencode(node["private-key"]) .. "@" .. host_format(node.server) .. ":" .. node.port
	local p = {}

	add_param(p, "publickey", node["public-key"])
	add_param(p, "address", build_local_address(node))
	add_param(p, "alpn", node.network == "h2" and "h2" or "h3")
	add_param(p, "sni", node.sni ~= "" and node.sni or "consumer-masque.cloudflareclient.com")
	add_param(p, "path", node.uri and node.uri:match("^https?://[^/]+(/.*)$"))

	if #p > 0 then
		link = link .. "?" .. table.concat(p, "&")
	end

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
	if not node.server or node.server == "" or not (node.port or (node.type == "hysteria2" and node.ports)) then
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

	if t == "vless" then return encode_vless(node)
	elseif t == "trojan" then return encode_trojan(node)
	elseif t == "vmess" then return encode_vmess(node)
	elseif t == "ss" then return encode_ss(node)
	elseif t == "hysteria" then return encode_hysteria(node)
	elseif t == "hysteria2" then return encode_hysteria2(node)
	elseif t == "tuic" then return encode_tuic(node)
	elseif t == "anytls" then return encode_anytls(node)
	elseif t == "snell" then return encode_snell(node)
	elseif t == "wireguard" then return encode_wireguard(node)
	elseif t == "masque" then return encode_masque(node)
	else api.log("订阅转换 → 丢弃不支持的节点：" .. node.name .. "，节点类型：" .. t)
	end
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
			api.log("订阅转换 → 已提取节点域名 DNS：" .. address)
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
	local skip_types = { direct = true, block = true, dns = true, selector = true, urltest = true }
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
		cipher = ob.method,
		flow = ob.flow,
		up = ob.up_mbps or ob.up,
		down = ob.down_mbps or ob.down,
		["auth-str"] = ob.auth_str,
		congestion_controller = ob.congestion_control,
		udp_relay_mode = ob.udp_relay_mode,
	}
	if type(ob.obfs) == "table" and ob.obfs.type then
		n.obfs = ob.obfs.type
		n["obfs-password"] = ob.obfs.password
	end
	if type(ob.tls) == "table" and ob.tls.enabled then
		n.tls = true
		n.servername = ob.tls.server_name
		n.sni = ob.tls.server_name
		n["skip-cert-verify"] = ob.tls.insecure == true
		n.alpn = ob.tls.alpn
		if type(ob.tls.utls) == "table" and ob.tls.utls.enabled then
			n["client-fingerprint"] = ob.tls.utls.fingerprint
		end
		if type(ob.tls.reality) == "table" and ob.tls.reality.enabled then
			n["reality-opts"] = {
				["public-key"] = ob.tls.reality.public_key,
				["short-id"] = ob.tls.reality.short_id,
			}
		end
	end
	if type(ob.transport) == "table" and ob.transport.type then
		local tr = ob.transport
		n.network = tr.type
		if tr.type == "ws" then
			n["ws-opts"] = { path = tr.path, headers = tr.headers }
		elseif tr.type == "grpc" then
			n["grpc-opts"] = { ["grpc-service-name"] = tr.service_name }
		elseif tr.type == "http" then
			local host_v = type(tr.host) == "table" and tr.host[1] or tr.host
			n["h2-opts"] = { path = tr.path, host = host_v and { host_v } or nil }
		elseif tr.type == "httpupgrade" then
			n.network = "ws"
			n["ws-opts"] = { path = tr.path, headers = tr.headers, ["v2ray-http-upgrade"] = true }
		elseif tr.type == "xhttp" then
			n["xhttp-opts"] = { path = tr.path, host = tr.host, mode = tr.mode, headers = tr.headers }
		end
	end
	if map_type == "wireguard" then
		n["private-key"] = ob.private_key
		n.ip = type(ob.local_address) == "table" and ob.local_address[1] or ob.local_address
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
	end
	return n, false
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

function unwrap_import_url(raw_input)
	local s = api.trim(tostring(raw_input or "")):gsub("^\239\187\191", "")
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

	local scheme_Rest = lower:match("^clash://(.*)$")
		or lower:match("^clashmeta://(.*)$")
		or lower:match("^mihomo://(.*)$")
		or lower:match("^sing%-box://(.*)$")
		or lower:match("^hiddify://(.*)$")
		or lower:match("^stash://(.*)$")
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

local SHARE_URI_PREFIX_PAT = "^[%s]*(vmess|vless|trojan|ss|hysteria2|hy2|hysteria|tuic|anytls|wireguard|wg|socks|socks5|http|https|snell|naive%+https)://"
local function looks_like_share_uris(txt)
	local first = txt:match("^[^\r\n]+") or ""
	local scheme = first:lower():match("^%s*([%w%+%-]+)://")
	if scheme then
		local known = {
			vmess = true, vless = true, trojan = true, ss = true,
			hysteria2 = true, hy2 = true, hysteria = true, tuic = true, anytls = true,
			wireguard = true, wg = true, socks = true, socks5 = true, socks5h = true,
			http = true, https = true, masque = true, snell = true,
			["naive+https"] = true, ["naive+quic"] = true,
		}
		if known[scheme] then return true end
	end
	return false
end

function parseClashNode(raw, remark, auto_dns, fetch_fn)
	if not raw then return "" end
	domain_redir = {}
	local trimmed = api.trim(raw)
	local is_singbox_json = false
	local data = nil

	if trimmed:sub(1, 1) == "{" then
		local j_ok, j_tbl = pcall(json.parse, trimmed)
		if j_ok and type(j_tbl) == "table" and (type(j_tbl.outbounds) == "table" or type(j_tbl.endpoints) == "table") and type(j_tbl.proxies) ~= "table" then
			is_singbox_json = true
			data = j_tbl
		end
	end

	if not is_singbox_json then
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
			api.log('订阅转换 → YAML 解析失败：' .. tostring(remark or ""))
			return ""
		end
		if not y_tbl or type(y_tbl) ~= "table" then return raw end
		if type(y_tbl.proxies) == "table" or type(y_tbl["proxy-providers"]) == "table" then
			data = y_tbl
		elseif type(y_tbl.outbounds) == "table" or type(y_tbl.endpoints) == "table" then
			is_singbox_json = true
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
	if is_singbox_json then
		api.log('检测到 Sing-Box JSON 订阅，正在进行转换 ...')
		for _, list_k in ipairs({ "outbounds", "endpoints" }) do
			for _, ob in ipairs(type(data[list_k]) == "table" and data[list_k] or {}) do
				local cnode, is_builtin = convert_singbox_outbound_to_clash(ob)
				if cnode then
					proxy_entries[#proxy_entries + 1] = cnode
				elseif not is_builtin and type(ob) == "table" then
					push_skip(ob.tag or ob.type or "unknown", "不支持的协议 (" .. tostring(ob.type or "unknown") .. ")")
				end
			end
		end
	else
		api.log('检测到 Clash 订阅，正在进行转换 ...')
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
	if not is_singbox_json and type(data["proxy-providers"]) == "table" and type(fetch_fn) == "function" then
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
		resolver = is_singbox_json and extract_singbox_sub_dns(data) or extract_clash_dns(data, nodes)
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

	local used = upload + download
	local rem_traffic = format_size(remain)
	local used_traffic = (total > 0) and format_size(used) or nil
	local total_traffic = (total > 0) and format_size(total) or nil
	local used_pct = nil
	if total > 0 then
		local pct = math.floor((used * 100) / total + 0.5)
		if pct < 0 then pct = 0 elseif pct > 100 then pct = 100 end
		used_pct = tostring(pct)
	end

	local expired_date
	local expire_ts = nil
	if expire and expire > 0 then
		local ok_t, t = pcall(os.date, "*t", expire)
		if ok_t and type(t) == "table" and t.year and t.year < 2100 then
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
