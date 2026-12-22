module("luci.passwall.util_xray", package.seeall)
local api = require "luci.passwall.api"
local sys = api.sys
local jsonc = api.jsonc
local fs = api.fs

local GLOBAL = {
	DNS_SERVER = {},
	DNS_HOSTNAME = {},
	VPS_EXCLUDE = {},
	SIDECAR_SINGBOX = {},
	SIDECAR_BATCH = false
}

local function get_system_ntp_domains()
	local list, seen = {}, {}
	pcall(function()
		api.uci:foreach("system", "timeserver", function(s)
			local srvs = s.server
			if type(srvs) == "string" then srvs = { srvs } end
			if type(srvs) == "table" then
				for _, v in ipairs(srvs) do
					v = (api.trim(v or "")):lower()
					if v ~= "" and not api.is_ip(v) and api.datatypes.hostname(v) and not seen[v] then
						seen[v] = true
						list[#list + 1] = v
					end
				end
			end
		end)
	end)
	local ok_su, simple_util = pcall(require, "luci.passwall.util_simple_shunt")
	if ok_su and simple_util and simple_util.COMMON_NTP_DOMAINS then
		for _, v in ipairs(simple_util.COMMON_NTP_DOMAINS) do
			if not seen[v] then seen[v] = true; list[#list + 1] = v end
		end
	end
	return list
end

local KNOWN_DOH_IPS = {
	["cloudflare-dns.com"] = "1.1.1.1",
	["one.one.one.one"] = "1.1.1.1",
	["security.cloudflare-dns.com"] = "1.1.1.2",
	["family.cloudflare-dns.com"] = "1.1.1.3",
	["dns.google"] = "8.8.8.8",
	["dns64.dns.google"] = "8.8.8.8",
	["dns.quad9.net"] = "9.9.9.9",
	["doh.opendns.com"] = "146.112.41.2",
	["dns.opendns.com"] = "208.67.222.222",
	["dns.adguard-dns.com"] = "94.140.14.14",
	["dns.adguard.com"] = "94.140.14.14",
	["unfiltered.adguard-dns.com"] = "94.140.14.140",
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

local xray_version = api.get_app_version("xray")

local xray_min_version = "26.9.9"

local function get_domain_excluded()
	local path = string.format("/etc/%s/rules/domains_excluded", api.c_config)
	local content = fs.readfile(path)
	if not content then return nil end
	local hosts = {}
	string.gsub(content, '[^' .. "\n" .. ']+', function(w)
		local s = api.trim(w)
		if s == "" then return end
		if s:find("#") and s:find("#") == 1 then return end
		if not s:find("#") or s:find("#") ~= 1 then table.insert(hosts, s) end
	end)
	if #hosts == 0 then hosts = nil end
	return hosts
end

local function get_log_level(s)
	if s == "warn" then s = "warning" end
	return s
end

local function _gen_outbound_impl(flag, node, tag, proxy_table)
	local result = nil
	if type(node) == "table" then
		node = api.clone(node)
		local node_id = node[".name"]
		if tag == nil then
			tag = node_id
		end
		local remarks = node.remarks

		local proxy_tag, dialer_proxy_tag, fragment, noise
		if proxy_table ~= nil and type(proxy_table) == "table" then
			proxy_tag = proxy_table.tag or nil
			fragment = (proxy_table.fragment and node.hysteria2_realms ~= "1") and true or nil
			noise = (proxy_table.noise and node.hysteria2_realms ~= "1") and true or nil
		end

		if node.type ~= "Xray" then
			if node.type == "Socks" then
				node.protocol = "socks"
				node.transport = "raw"
			else
				local new_port
				local run_socks_instance = true
				if NO_RUN then
					TMP_PORT = TMP_PORT and TMP_PORT + 1 or 3001
					new_port = TMP_PORT
					run_socks_instance = nil
				else
					local relay_port = (proxy_tag and node.port) and tostring(node.port) or ""
					if relay_port == "" then
						local cache = api.get_socks_port_by_cache(node_id)
						if cache then
							new_port = cache
							run_socks_instance = nil
						end
					end
					if run_socks_instance then
						new_port = api.get_new_port()
						local can_batch_sb = GLOBAL.SIDECAR_BATCH and relay_port == ""
							and tostring(node.type or ""):lower() == "sing-box"
							and node.chain_proxy ~= "1" and node.chain_proxy ~= "2"
							and not (node.protocol and node.protocol:find("^_"))
							and api.finded_com("sing-box") ~= nil and api.check_singbox_version()
						if can_batch_sb then
							GLOBAL.SIDECAR_SINGBOX[#GLOBAL.SIDECAR_SINGBOX + 1] = {
								node_id = node_id,
								port = new_port,
							}
							api.set_socks_port_to_cache(node_id, new_port)
						else
							local config_file = string.format("nodesocks_%s_%s.json", node_id, new_port)
							if tag and node_id and not tag:find(node_id) then
								config_file = string.format("nodesocks_%s_%s_%s.json", tag, node_id, new_port)
							end
							sys.call(string.format('/usr/share/passwall/app.sh run_socks "%s"> /dev/null',
								string.format("flag=%s node=%s bind=%s socks_port=%s config_file=%s relay_port=%s",
									new_port, --flag
									node_id, --node
									"127.0.0.1", --bind
									new_port, --socks port
									config_file, --config file
									relay_port --relay port
									)
								)
							)
							if relay_port == "" then
								api.set_socks_port_to_cache(node_id, new_port)
							end
						end
					end
				end
				if new_port then
					node = {}
					node.protocol = "socks"
					node.transport = "raw"
					node.address = "127.0.0.1"
					node.port = new_port
				end
			end
			node.stream_security = "none"
			proxy_tag = "socks <- " .. node_id
		else
			dialer_proxy_tag = proxy_tag
		end

		if node.type == "Xray" then
			if node.tls and node.tls == "1" then
				node.stream_security = "tls"
				if node.type == "Xray" and node.reality and node.reality == "1" then
					node.stream_security = "reality"
				end
			end
		end

		local wg_reserved = nil
		if node.protocol == "wireguard" then
			if type(node.wireguard_reserved) == "table" then
				wg_reserved = #node.wireguard_reserved > 0 and node.wireguard_reserved or nil
			elseif type(node.wireguard_reserved) == "string" and node.wireguard_reserved ~= "" then
				local bytes = {}
				if not node.wireguard_reserved:match("[^%d,]+") then
					node.wireguard_reserved:gsub("%d+", function(b)
						bytes[#bytes + 1] = tonumber(b)
					end)
				else
					local decoded = api.base64Decode(node.wireguard_reserved) or ""
					for i = 1, #decoded do
						bytes[i] = decoded:byte(i)
					end
				end
				wg_reserved = #bytes > 0 and bytes or nil
			end
		end

		if node.protocol == "hysteria2" then
			node.protocol = "hysteria"
			node.transport = "hysteria"
			node.stream_security = "tls"
		end
		if node.protocol == "masque" then
			node.transport = "masque"
			node.stream_security = "tls"
			node.utls = nil
		end

		if node.protocol == "http" and node.stream_security == "tls" then
			node.transport = "raw"
		end

		if remarks then
			tag = tag .. ":" .. remarks
		end

		node.address = (node.address or ""):lower()
		local node_domains, download_sockopt = {}
		if api.datatypes.hostname(node.address) and not api.is_ip(node.address) then table.insert(node_domains, node.address) end

		result = {
			_id = node_id,
			_flag = flag,
			_flag_proxy_tag = proxy_tag,
			tag = tag,
			protocol = node.protocol,
			-- todo: remove mux
			mux = (node.protocol ~= "masque" and api.compare_versions(xray_version, "<=", "26.11.9")) and {
				enabled = (node.mux == "1") and true or false,
				xudpProxyUDP443 = (node.mux == "1" and node.xudp_proxy_udp443 and node.xudp_proxy_udp443 ~= "") and node.xudp_proxy_udp443 or nil,
				concurrency = (node.mux == "1" and ((node.mux_concurrency) and tonumber(node.mux_concurrency) or -1)) or nil,
				xudpConcurrency = (node.mux == "1" and ((node.xudp_concurrency) and tonumber(node.xudp_concurrency) or 8)) or nil
			} or nil,
			-- 底层传输配置
			streamSettings = (node.streamSettings or dialer_proxy_tag or node.protocol == "vmess" or node.protocol == "vless" or node.protocol == "socks" or node.protocol == "shadowsocks" or node.protocol == "trojan" or node.protocol == "hysteria" or node.protocol == "http" or node.protocol == "masque") and {
				sockopt = {
					mark = 255,
					domainStrategy = node.domain_strategy or "UseIP",
					tcpFastOpen = (node.tcp_fast_open == "1") and true or nil,
					tcpMptcp = (node.tcpMptcp == "1") and true or nil,
					happyEyeballs = (node.happy_eyeballs == "1") and {
						TryDelayMs = 250,
						PrioritizeIPv6 = false,
						Interleave = 1,
						MaxConcurrentTry = 4
					} or nil,
					dialerProxy = dialer_proxy_tag,
				},
				method = node.transport,
				security = node.stream_security,
				tlsSettings = (node.stream_security == "tls") and {
					serverName = node.tls_serverName,
					allowInsecure = (node.tls_allowInsecure == "1") and true or nil,
					fingerprint = (node.type == "Xray" and node.utls == "1" and node.fingerprint and node.fingerprint ~= "") and node.fingerprint or nil,
					pinnedPeerCertSha256 = (node.tls_allowInsecure ~= "1" and node.tls_pinSHA256 and node.tls_pinSHA256 ~= "") and api.sha256_sb_xray(node.tls_pinSHA256) or "",
					verifyPeerCertByName = (node.tls_allowInsecure ~= "1" and node.tls_CertByName) or "",
					echConfigList = (node.ech == "1") and node.ech_config or nil,
					certificates = (node.tls_allowInsecure ~= "1" and node.tls_certificate == "1" and node.tls_certificate_pem ~= "") and {
						certificate = api.split(node.tls_certificate_pem:gsub("\\n", "\n"), "\n"),
						usage = "verify"
					} or nil,
					cipherSuites = node.cipherSuites or nil
				} or nil,
				realitySettings = (node.stream_security == "reality") and {
					serverName = node.tls_serverName,
					publicKey = node.reality_publicKey,
					shortId = node.reality_shortId or "",
					spiderX = node.reality_spiderX or "/",
					fingerprint = (node.type == "Xray" and node.fingerprint and node.fingerprint ~= "") and node.fingerprint or "chrome",
					mldsa65Verify = (node.use_mldsa65Verify == "1") and node.reality_mldsa65Verify or nil
				} or nil,
				rawSettings = ((node.transport == "raw" or node.transport == "tcp") and node.protocol ~= "socks" and (node.tcp_guise and node.tcp_guise ~= "none")) and {
					header = {
						type = node.tcp_guise,
						request = (node.tcp_guise == "http") and {
							path = node.tcp_guise_http_path and (function()
									local t, r = node.tcp_guise_http_path, {}
									for _, v in ipairs(t) do
										r[#r + 1] = (v == "" and "/" or v)
									end
									return r
								end)() or {"/"},
							headers = (function()
								local host = node.tcp_guise_http_host
								if type(host) == "table" then
									local hosts = {}
									for _, value in ipairs(host) do
										value = api.trim(value)
										if value ~= "" then hosts[#hosts + 1] = value end
									end
									host = #hosts > 0 and hosts or nil
								elseif host == "" then
									host = nil
								end
								local user_agent = node.user_agent ~= "" and node.user_agent or nil
								if not host and not user_agent then return nil end
								-- Xray replaces its whole default header map when any header is set.
								return {
									Host = host or {"www.baidu.com", "www.bing.com"},
									["User-Agent"] = user_agent and {user_agent} or nil
								}
							end)()
						} or nil
					}
				} or nil,
				kcpSettings = (node.transport == "mkcp") and {
					mtu = (node.mkcp_mtu and node.mkcp_mtu ~= "") and tonumber(node.mkcp_mtu) or 1350,
					tti = 50,
					uplinkCapacity = 12,
					downlinkCapacity = 100,
					cwndMultiplier = 1,
					maxSendingWindow = 2 * 1024 * 1024
				} or nil,
				wsSettings = (node.transport == "ws") and {
					path = node.ws_path or "/",
					host = node.ws_host,
					headers = node.user_agent and {
						["User-Agent"] = node.user_agent
					} or nil,
					maxEarlyData = tonumber(node.ws_maxEarlyData) or nil,
					earlyDataHeaderName = (node.ws_earlyDataHeaderName) and node.ws_earlyDataHeaderName or nil,
					heartbeatPeriod = tonumber(node.ws_heartbeatPeriod) or nil
				} or nil,
				grpcSettings = (node.transport == "grpc") and {
					serviceName = node.grpc_serviceName,
					multiMode = (node.grpc_mode == "multi") and true or false,
					idle_timeout = node.grpc_idle_timeout and (tonumber(node.grpc_idle_timeout) < 10 and 10 or tonumber(node.grpc_idle_timeout)) or nil,
					health_check_timeout = tonumber(node.grpc_health_check_timeout) or nil,
					permit_without_stream = (node.grpc_permit_without_stream == "1") and true or false,
					initial_windows_size = node.grpc_initial_windows_size and tonumber(node.grpc_initial_windows_size) or 0,
					user_agent = node.user_agent
				} or nil,
				httpupgradeSettings = (node.transport == "httpupgrade") and {
					path = node.httpupgrade_path or "/",
					host = node.httpupgrade_host,
					headers =  node.user_agent and {
						["User-Agent"] = node.user_agent
					} or nil
				} or nil,
				xhttpSettings = (node.transport == "xhttp") and {
					mode = node.xhttp_mode or "auto",
					path = node.xhttp_path or "/",
					host = node.xhttp_host,
					extra = (function()
						local extra = {}
						if node.xhttp_extra then
							local ok, parsed = pcall(jsonc.parse, api.base64Decode(node.xhttp_extra))
							if ok and type(parsed) == "table" then
								extra = parsed.extra or parsed.Extra or parsed
							end
						end
						local download = extra.downloadSettings or extra.DownloadSettings
						if type(download) == "table" then
							local sockopt = download.sockopt or download.Sockopt or {}
							if not download.Sockopt then download.sockopt = sockopt end
							if not (sockopt.mark or sockopt.Mark) then sockopt.mark = 255 end
							local strategy = sockopt.domainStrategy or sockopt.DomainStrategy
							local address = download.address or download.Address
							if type(address) == "string" and api.datatypes.hostname(address) and not api.is_ip(address)
								and (not strategy or (strategy ~= "" and strategy:lower() ~= "asis")) then
								table.insert(node_domains, address:lower())
								if not strategy then download_sockopt = sockopt end
							end
						end
						-- 处理 User-Agent
						if node.user_agent and node.user_agent ~= "" then
							extra.headers = extra.headers or {}
							if not extra.headers["User-Agent"] and not extra.headers["user-agent"] then
								extra.headers["User-Agent"] = node.user_agent
							end
						end
						return api.cleanEmptyTables(extra)
					end)()
				} or nil,
				masqueSettings = (node.protocol == "masque") and {
					path = (node.masque_path and node.masque_path ~= "") and node.masque_path or nil,
					xmux = (tonumber(node.masque_xmux_connections) or 0) > 0 and {
						maxConnections = tonumber(node.masque_xmux_connections)
					} or nil,
					warp = (node.masque_warp == "1") and {
						privateKey = (node.masque_warp_private_key or ""):gsub("\\n", "\n"),
						publicKey = (node.masque_warp_public_key or ""):gsub("\\n", "\n"),
						address = node.masque_warp_address
					} or nil,
					headers = (function()
						local headers = {}
						if node.masque_warp ~= "1" and ((node.username and node.username ~= "") or (node.password and node.password ~= "")) then
							headers["authorization"] = "Basic " .. api.base64Encode((node.username or "") .. ":" .. (node.password or ""))
						end
						if node.user_agent and node.user_agent ~= "" then
							headers["user-agent"] = node.user_agent
						end
						for line in (node.masque_headers or ""):gsub("\\n", "\n"):gmatch("[^\r\n]+") do
							local key, value = line:match("^%s*([^:]+):%s*(.-)%s*$")
							if key then headers[api.trim(key):lower()] = value end
						end
						return next(headers) and headers or nil
					end)()
				} or nil,
				hysteriaSettings = (node.transport == "hysteria") and {
					version = 2,
					auth = node.hysteria2_auth_password
				} or nil,
				finalmask = (function()
					local finalmask = {}
					local TP = node.transport
					if TP == "mkcp" then
						local s = { type = "mkcp-legacy" }
						if node.mkcp_seed and node.mkcp_seed ~= "" then
							s.settings = { value = node.mkcp_seed }
						end
						local udp = { s }
						local map = {none = "none", srtp = "srtp", utp = "utp", ["wechat-video"] = "wechat",
							dtls = "dtls", wireguard = "wireguard", dns = "dns"}
						if node.mkcp_guise and node.mkcp_guise ~= "none" then
							local g = { type = "mkcp-legacy" }
							g.settings = { header = map[node.mkcp_guise] }
							if node.mkcp_guise == "dns" and node.mkcp_domain and node.mkcp_domain ~= "" then
								g.settings.value = node.mkcp_domain
							end
							udp[#udp+1] = g
						end
						finalmask.udp = udp
					elseif TP == "hysteria" then
						local udp = {}
						if node.hysteria2_obfs_type and node.hysteria2_obfs_type ~= "" then
							local o = {
								type = "salamander",
								settings = node.hysteria2_obfs_password and {
									password = node.hysteria2_obfs_password
								} or nil
							}
							if node.hysteria2_obfs_type == "gecko" then
								local min = tonumber(node.hysteria2_obfs_MinPacketSize) or 512
								local max = tonumber(node.hysteria2_obfs_MaxPacketSize) or 1200
								if min <= 0 or min > max or max > 2048 then
									min = 512
									max = 1200
								end
								o.settings.packetSize = min .. "-" .. max
							end
							udp[#udp+1] = o
						end
						if node.hysteria2_realms == "1" then
							local realm = api.parse_realm_uri(node.hysteria2_realm_url)
							local url, stun
							if realm then
								url = realm.scheme .. "://" .. realm.token .. "@" .. realm.server_url .. "/" .. realm.realm_id
								stun = realm.stun_servers or node.hysteria2_realm_stun
							end
							local r = {
								type = "realm",
								settings = {
									url = url,
									stunServers = stun,
									portMapping = (node.hysteria2_realm_upnp == "1") and { enabled = true } or nil
								}
							}
							udp[#udp+1] = r
						elseif node.hysteria2_hop and node.hysteria2_hop ~= "" then
							udp[#udp+1] = {
								type = "udphop",
								settings = {
									mode = "intervallocal,intervalremote",
									remotePorts = string.gsub(node.hysteria2_hop, ":", "-"),
									interval = (function(v)
										if not v then return 30 end
										if v:find("-", 1, true) then
											local min, max = v:match("^(%d+)%-(%d+)$")
											min = tonumber(min)
											max = tonumber(max)
											if min and max then
												min = (min >= 5) and min or 5
												max = (max >= min) and max or min
												return min .. "-" .. max
											end
											return 30
										end
										v = tonumber((v or "30"):match("^%d+"))
										return (v and v >= 5) and v or 30
									end)(node.hysteria2_hop_interval)
								}
							}
						end
						finalmask.udp = udp
						local up = tonumber(node.hysteria2_up_mbps) or 0
						local down = tonumber(node.hysteria2_down_mbps) or 0
						finalmask.quicParams = {
							congestion = (up <= 0 and down <= 0) and "bbr" or "brutal",
							brutalUp = up > 0 and (up .. "mbps") or nil,
							brutalDown = down > 0 and (down .. "mbps") or nil,
							maxIdleTimeout = (function(t)
								t = tonumber(tostring(t or "30"):match("^%d+"))
								return (t and t >= 4 and t <= 120) and t or 30
							end)(node.hysteria2_idle_timeout),
							keepAlivePeriod = (function(t)
								t = tonumber(tostring(t or "0"):match("^%d+"))
								return (t and t >= 2 and t <= 60) and t or nil
							end)(node.hysteria2_keep_alive_period),
							disablePathMTUDiscovery = node.hysteria2_disable_mtu_discovery == "1",
							initStreamReceiveWindow = tonumber(node.hysteria2_stream_recv_win) and tonumber(node.hysteria2_stream_recv_win)*1048576 or nil,
							maxStreamReceiveWindow = tonumber(node.hysteria2_stream_recv_win) and tonumber(node.hysteria2_stream_recv_win)*1048576 or nil,
							initConnectionReceiveWindow = tonumber(node.hysteria2_conn_recv_win) and tonumber(node.hysteria2_conn_recv_win)*1048576 or nil,
							maxConnectionReceiveWindow = tonumber(node.hysteria2_conn_recv_win) and tonumber(node.hysteria2_conn_recv_win)*1048576 or nil,
						}
					end
					if fragment and fragment_table and ({raw=1, ws=1, httpupgrade=1, grpc=1, xhttp=1})[TP] then
						finalmask.tcp = finalmask.tcp or {}
						table.insert(finalmask.tcp, 1, api.clone(fragment_table))
					end
					if noise and noise_table and (TP == "mkcp" or (TP == "xhttp" and node.alpn == "h3")) then
						finalmask.udp = finalmask.udp or {}
						table.insert(finalmask.udp, 1, api.clone(noise_table))
					end
					if node.finalmask and node.finalmask ~= "" then
						local ok, fm = pcall(jsonc.parse, api.base64Decode(node.finalmask))
						if ok and type(fm) == "table" then
							finalmask = fm
						end
					end
					return api.cleanEmptyTables(finalmask)
				end)()
			} or nil,
			settings = {
				address = (node.protocol == "wireguard") and node.wireguard_local_address or node.address,
				port = tonumber(node.port),
				id = (node.protocol == "vmess" or node.protocol == "vless") and node.uuid or nil,
				encryption = (node.protocol == "vless") and ((node.encryption and node.encryption ~= "") and node.encryption or "none") or nil,
				flow = (node.protocol == "vless" and (node.tls == "1" or (node.encryption and node.encryption ~= "" and node.encryption ~= "none"))
					and node.flow and node.flow ~= "") and node.flow or nil,
				security = (node.protocol == "vmess") and node.security or nil,
				user = (node.protocol == "socks" or node.protocol == "http") and node.username or nil,
				pass = (node.protocol == "socks" or node.protocol == "http") and node.password or nil,
				password = (node.protocol == "shadowsocks" or node.protocol == "trojan") and node.password or nil,
				method = (node.protocol == "shadowsocks") and ((node.method == "chacha20-ietf-poly1305" and "chacha20-poly1305") or
					(node.method == "xchacha20-ietf-poly1305" and "xchacha20-poly1305") or (node.method ~= "" and node.method) or nil) or nil,
				secretKey = (node.protocol == "wireguard") and node.wireguard_secret_key or nil,
				peers = (node.protocol == "wireguard") and {
					{
						publicKey = node.wireguard_public_key,
						endpoint = (api.is_ipv6(node.address) and ("[" .. node.address .. "]") or node.address) .. ":" .. node.port,
						preSharedKey = node.wireguard_preSharedKey,
						keepAlive = node.wireguard_keepAlive and tonumber(node.wireguard_keepAlive) or nil
					}
				} or nil,
				mtu = (node.protocol == "wireguard" and node.wireguard_mtu) and tonumber(node.wireguard_mtu) or nil,
				reserved = wg_reserved,
				version = (node.protocol == "hysteria") and 2 or nil,
				level = 0,
				multiplex = (node.mux == "1" and (node.protocol == "vless" or node.protocol == "vmess") and api.compare_versions(xray_version, ">", "26.11.9")) and {
					xudpProxyUDP443 = (node.xudp_proxy_udp443 and node.xudp_proxy_udp443 ~= "") and node.xudp_proxy_udp443 or nil,
					-- Legacy Mux uses negative values to disable the corresponding pool; Multiplex uses 0.
					maxInnerConns = math.max(0, tonumber(node.mux_concurrency) or 0),
					xudpMaxInnerConns = math.max(0, tonumber(node.xudp_concurrency) or 8)
				} or nil
			}
		}

		if node.protocol == "hysteria" and node.hysteria2_realms == "1" then
			local realm = api.parse_realm_uri(node.hysteria2_realm_url)
			if realm then
				result.settings.address = realm.address
				result.settings.port = realm.port
			end
		end

		if node.protocol == "wireguard" then
			result.settings.noKernelTun = true
			if node.finalmask and node.finalmask ~= "" then
				local ok, fm = pcall(jsonc.parse, api.base64Decode(node.finalmask))
				if ok and type(fm) == "table" then
					result.streamSettings = result.streamSettings or {}
					result.streamSettings.finalmask = fm
				end
			end
		end

		local alpn = {}
		if node.alpn and node.alpn ~= "default" then
			string.gsub(node.alpn, '[^' .. "," .. ']+', function(w)
				table.insert(alpn, w)
			end)
		end
		if alpn and #alpn > 0 then
			if result.streamSettings.tlsSettings then
				result.streamSettings.tlsSettings.alpn = alpn
			end
		end

		local dns_proto = node.domain_resolver
		if #node_domains > 0 and dns_proto and dns_proto ~= "" and (node.domain_resolver_dns or node.domain_resolver_dns_https) then
			local config_address
			local config_port
			if dns_proto == "https" then
				local _a = api.parseDoH(node.domain_resolver_dns_https)
				if _a then
					config_address = _a.url
					config_port = _a.port or 443
					if _a.hostname and api.datatypes.hostname(_a.hostname) then
						GLOBAL.DNS_HOSTNAME[_a.hostname] = true
					end
				end
			else
				local server_address = node.domain_resolver_dns
				config_port = 53
				local split = api.split(server_address, ":")
				if #split > 1 then
					server_address = split[1]
					config_port = tonumber(split[#split])
				end
				config_address = server_address
				if dns_proto == "tcp" then
					config_address = dns_proto .. "://" .. server_address .. ":" .. config_port
				end
			end
			if not config_address or config_address == "" then return result end
			-- 仅自定义节点 DNS 时，让未指定解析策略的下载通道跟随上行。
			if download_sockopt then
				local upload = result.streamSettings.sockopt
				download_sockopt.domainStrategy = upload.domainStrategy ~= "" and upload.domainStrategy or "UseIP"
				if upload.happyEyeballs and not (download_sockopt.happyEyeballs or download_sockopt.HappyEyeballs) then
					download_sockopt.happyEyeballs = api.clone(upload.happyEyeballs)
				end
			end
			local dns_key = dns_proto .. "|" .. config_address .. "|" .. tostring(config_port)
			if not GLOBAL.DNS_SERVER[dns_key] then
				GLOBAL.DNS_SERVER[dns_key] = {
					tag = "dns-node-" .. api.gen_random_char(),
					-- queryStrategy = node.domain_strategy or "UseIP",
					address = config_address,
					port = config_port,
					finalQuery = true,
					disableCache = false,
					serveStale = true,
					domains = {}
				}
			end
			for _, address in ipairs(node_domains) do
				local exists
				local domain = "full:" .. address
				for _, d in ipairs(GLOBAL.DNS_SERVER[dns_key].domains) do
					if d == domain then exists = true; break end
				end
				if not exists then table.insert(GLOBAL.DNS_SERVER[dns_key].domains, domain) end
				GLOBAL.VPS_EXCLUDE[address] = true
			end
		end
	end
	return result
end

function gen_outbound(flag, node, tag, proxy_table, no_run_override)
	if no_run_override == nil then
		return _gen_outbound_impl(flag, node, tag, proxy_table)
	end
	local prev_no_run = NO_RUN
	NO_RUN = no_run_override
	local ok, res = pcall(_gen_outbound_impl, flag, node, tag, proxy_table)
	NO_RUN = prev_no_run
	if not ok then error(res) end
	return res
end

function gen_config_server(node)
	local settings = nil
	local routing = nil
	local outbounds = {
		{ protocol = "freedom", tag = "direct", settings = { finalRules = {{ action = "allow" }}}}, { protocol = "blackhole", tag = "blocked" }
	}

	local users = node.users or {}
	local users = nil
	if node.users and #node.users > 0 then
		users = {}
		for i, v in ipairs(node.users) do
			local user = api.uci_get_s(v) or {}
			if user[".type"] == "user" then
				local u = {}
				if node.protocol == "socks" or node.protocol == "http" then
					u.user = user.username
					u.pass = user.password
				end
				if node.protocol == "masque" then
					u.email = user.username
					u.pass = user.password
				end
				if node.protocol == "shadowsocks" or node.protocol == "trojan" then
					u.email = user.username
					u.password = user.password
				end
				if node.protocol == "vmess" then
					u.email = user.username
					u.id = user.uuid
					u.alterId = 0
				end
				if node.protocol == "vless" then
					u.email = user.username
					u.id = user.uuid
					u.flow = node.flow
				end
				if node.protocol == "hysteria2" then
					u.email = user.username
					u.auth = user.password
				end
				if node.protocol == "wireguard" then
					u.publicKey = user.wireguard_public_key
					u.preSharedKey = user.wireguard_pre_shared_key
					u.keepAlive = 0
					u.allowedIPs = user.allowed_ips
				end
				users[#users + 1] = u
			end
		end
		if #users == 0 then
			users = nil
		end
	end

	if node.protocol == "vless" then
		settings = {
			users = users,
			decryption = (node.decryption and node.decryption ~= "") and node.decryption or "none"
		}
	elseif node.protocol == "vmess" then
		if users then
			settings = {
				users = users
			}
		end
	elseif node.protocol == "socks" then
		settings = {
			udp = ("1" == node.udp_forward) and true or false,
			auth = users and "password" or "noauth",
			accounts = users
		}
	elseif node.protocol == "http" then
		settings = {
			allowTransparent = false,
			accounts = users
		}
		node.transport = "raw"
		node.tcp_guise = "none"
	elseif node.protocol == "shadowsocks" then
		settings = {
			method = node.method,
			password = node.ss_password,
			users = users,
			network = node.ss_network or "tcp,udp"
		}
	elseif node.protocol == "trojan" then
		if users then
			settings = {
				users = users
			}
		end
	elseif node.protocol == "hysteria2" then
		settings = {
			version = 2,
			users = users
		}
	elseif node.protocol == "masque" then
		node.transport = "masque"
		node.tls = "1"
		node.reality = nil
		node.alpn = nil
		node.fallback = nil
		node.finalmask = nil
		settings = {
			users = users,
			address = node.masque_address,
			mtu = tonumber(node.masque_mtu or 1280)
		}
	elseif node.protocol == "tunnel" then
		settings = {
			allowedNetwork = node.d_protocol,
			rewriteAddress = node.d_address,
			rewritePort = tonumber(node.d_port)
		}
	elseif node.protocol == "wireguard" then
		settings = {
			secretKey = node.wireguard_private_key,
			--address = node.wireguard_local_address,
			--noKernelTun = node.wireguard_system_interface ~= "1" and true or false,
			mtu = tonumber(node.wireguard_mtu or 1420),
			peers = users
		}
	end

	if node.fallback and node.fallback == "1" and type(node.fallback_list) == "table" then
		local fallbacks = {}
		for i = 1, #node.fallback_list do
			local fallbackStr = node.fallback_list[i]
			if fallbackStr then
				local tmp = {}
				string.gsub(fallbackStr, '[^,]+', function(w)
					table.insert(tmp, w)
				end)
				local dest = tmp[1] or ""
				local path = tmp[2]
				local xver = tonumber(tmp[3])
				if not dest:find("%.") then
					dest = tonumber(dest)
				end
				fallbacks[i] = {
					path = path,
					dest = dest,
					xver = xver
				}
			end
		end
		settings.fallbacks = fallbacks
	end

	routing = {
		domainStrategy = "IPOnDemand",
		rules = {
			{
				ip = {"10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16"},
				outboundTag = (node.accept_lan == nil or node.accept_lan == "0") and "blocked" or "direct"
			}
		}
	}

	if node.outbound_node then
		local outbound = nil
		if node.outbound_node == "_iface" and node.outbound_node_iface then
			outbound = {
				protocol = "freedom",
				tag = "outbound",
				streamSettings = {
					sockopt = {
						mark = 255,
						interface = node.outbound_node_iface
					}
				},
				settings = {
					finalRules = {{ action = "allow" }}
				}
			}
			sys.call(string.format("mkdir -p %s && touch %s/%s", api.TMP_IFACE_PATH, api.TMP_IFACE_PATH, node.outbound_node_iface))
		else
			local outbound_node_t = api.uci_get_c(node.outbound_node)
			if node.outbound_node == "_socks" or node.outbound_node == "_http" then
				outbound_node_t = {
					type = node.type,
					protocol = node.outbound_node:gsub("_", ""),
					transport = "raw",
					address = node.outbound_node_address,
					port = node.outbound_node_port,
					username = (node.outbound_node_username and node.outbound_node_username ~= "") and node.outbound_node_username or nil,
					password = (node.outbound_node_password and node.outbound_node_password ~= "") and node.outbound_node_password or nil,
				}
			end
			outbound = require("luci.passwall.util_xray").gen_outbound(nil, outbound_node_t, "outbound")
		end
		if outbound then
			table.insert(outbounds, 1, outbound)
		end
	end

	if node.protocol == "hysteria2" then
		node.protocol = "hysteria"
		node.transport = "hysteria"
		node.tls = "1"
	end

	local config = {
		log = {
			-- error = "/tmp/etc/passwall_server/log/" .. user[".name"] .. ".log",
			loglevel = ("1" == node.log) and get_log_level(node.loglevel) or "none"
		},
		-- 传入连接
		inbounds = {
			{
				listen = "::",
				port = tonumber(node.port),
				protocol = node.protocol,
				settings = settings,
				streamSettings = {
					method = node.transport,
					security = "none",
					masqueSettings = (node.protocol == "masque") and {
						path = (node.masque_path and node.masque_path ~= "") and node.masque_path or nil
					} or nil,
					tlsSettings = ("1" == node.tls) and {
						disableSystemRoot = false,
						certificates = {
							{
								certificateFile = (node.tls_use_pem ~= "1") and node.tls_certificateFile or nil,
								keyFile = (node.tls_use_pem ~= "1") and node.tls_keyFile or nil,
								certificate = (node.tls_use_pem == "1" and node.tls_certificate) and api.split(node.tls_certificate:gsub("\\n", "\n"), "\n") or nil,
								key = (node.tls_use_pem == "1" and node.tls_key) and api.split(node.tls_key:gsub("\\n", "\n"), "\n") or nil
							}
						},
						echServerKeys = (node.ech == "1") and node.ech_key or nil
					} or nil,
					rawSettings = (node.transport == "raw" or node.transport == "tcp") and {
						header = {
							type = node.tcp_guise,
							request = (node.tcp_guise == "http") and {
								path = node.tcp_guise_http_path and (function()
										local t, r = node.tcp_guise_http_path, {}
										for _, v in ipairs(t) do
											r[#r + 1] = (v == "" and "/" or v)
										end
										return r
									end)() or {"/"},
								headers = {
									Host = node.tcp_guise_http_host or {}
								}
							} or nil
						}
					} or nil,
					kcpSettings = (node.transport == "mkcp") and {
						mtu = (node.mkcp_mtu and node.mkcp_mtu ~= "") and tonumber(node.mkcp_mtu) or 1350,
						tti = 50,
						uplinkCapacity = 12,
						downlinkCapacity = 100,
						cwndMultiplier = 1,
						maxSendingWindow = 2 * 1024 * 1024
					} or nil,
					wsSettings = (node.transport == "ws") and {
						host = node.ws_host or nil,
						path = node.ws_path
					} or nil,
					grpcSettings = (node.transport == "grpc" and node.grpc_serviceName) and {
						serviceName = node.grpc_serviceName
					} or nil,
					httpupgradeSettings = (node.transport == "httpupgrade") and {
						path = node.httpupgrade_path or "/",
						host = node.httpupgrade_host
					} or nil,
					xhttpSettings = (node.transport == "xhttp") and {
						path = node.xhttp_path or "/",
						host = node.xhttp_host,
						maxUploadSize = node.xhttp_maxuploadsize,
						maxConcurrentUploads = node.xhttp_maxconcurrentuploads
					} or nil,
					hysteriaSettings = (node.transport == "hysteria") and {
						version = 2
					} or nil,
					finalmask = (function()
						local finalmask = {}
						if node.transport == "mkcp" then
							local s = { type = "mkcp-legacy" }
							if node.mkcp_seed and node.mkcp_seed ~= "" then
								s.settings = { value = node.mkcp_seed }
							end
							local udp = { s }
							local map = {none = "none", srtp = "srtp", utp = "utp", ["wechat-video"] = "wechat",
								dtls = "dtls", wireguard = "wireguard", dns = "dns"}
							if node.mkcp_guise and node.mkcp_guise ~= "none" then
								local g = { type = "mkcp-legacy" }
								g.settings = { header = map[node.mkcp_guise] }
								if node.mkcp_guise == "dns" and node.mkcp_domain and node.mkcp_domain ~= "" then
									g.settings.value = node.mkcp_domain
								end
								udp[#udp+1] = g
							end
							finalmask.udp = udp
						elseif node.transport == "hysteria" then
							local udp = {}
							if node.hysteria2_obfs_type and node.hysteria2_obfs_type ~= "" then
								local o = {
									type = "salamander",
									settings = node.hysteria2_obfs_password and {
										password = node.hysteria2_obfs_password
									} or nil
								}
								if node.hysteria2_obfs_type == "gecko" then
									local min = tonumber(node.hysteria2_obfs_MinPacketSize) or 512
									local max = tonumber(node.hysteria2_obfs_MaxPacketSize) or 1200
									if min <= 0 or min > max or max > 2048 then
										min = 512
										max = 1200
									end
									o.settings.packetSize = min .. "-" .. max
								end
								udp[#udp+1] = o
							end
							if node.hysteria2_realms == "1" then
								local realm = api.parse_realm_uri(node.hysteria2_realm_url)
								local url, stun
								if realm then
									url = realm.scheme .. "://" .. realm.token .. "@" .. realm.server_url .. "/" .. realm.realm_id
									stun = realm.stun_servers or node.hysteria2_realm_stun
								end
								local r = {
									type = "realm",
									settings = {
										url = url,
										stunServers = stun,
										portMapping = (node.hysteria2_realm_upnp == "1") and { enabled = true } or nil
									}
								}
								udp[#udp+1] = r
							end
							finalmask.udp = udp
							local ignore = tonumber(node.hysteria2_ignore_client_bandwidth) == 1
							local up = (not ignore) and tonumber(node.hysteria2_up_mbps) or 0
							local down = (not ignore) and tonumber(node.hysteria2_down_mbps) or 0
							finalmask.quicParams = {
								congestion = (up <= 0 and down <= 0) and "bbr" or "brutal",
								brutalUp = up > 0 and (up .. "mbps") or nil,
								brutalDown = down > 0 and (down .. "mbps") or nil
							}
						end
						if node.finalmask and node.finalmask ~= "" then
							local ok, fm = pcall(jsonc.parse, api.base64Decode(node.finalmask))
							if ok and type(fm) == "table" then
								finalmask = fm
							end
						end
						return api.cleanEmptyTables(finalmask)
					end)(),
					sockopt = {
						tcpFastOpen = (node.tcp_fast_open == "1") and true or nil,
						acceptProxyProtocol = (node.acceptProxyProtocol and node.acceptProxyProtocol == "1") and true or false
					}
				}
			}
		},
		-- 传出连接
		outbounds = outbounds,
		routing = routing,
		version = {
			min = xray_min_version
		}
	}

	local alpn = {}
	if node.alpn and node.alpn ~= "default" then
		string.gsub(node.alpn, '[^' .. "," .. ']+', function(w)
			table.insert(alpn, w)
		end)
	end
	if alpn and #alpn > 0 then
		if config.inbounds[1].streamSettings.tlsSettings then
			config.inbounds[1].streamSettings.tlsSettings.alpn = alpn
		end
	end

	if "1" == node.tls then
		config.inbounds[1].streamSettings.security = "tls"
		if "1" == node.reality then
			config.inbounds[1].streamSettings.tlsSettings = nil
			config.inbounds[1].streamSettings.security = "reality"
			config.inbounds[1].streamSettings.realitySettings = {
				show = false,
				dest = node.reality_dest,
				serverNames = node.reality_serverNames or {},
				privateKey = node.reality_private_key,
				shortIds = node.reality_shortId or "",
				mldsa65Seed = (node.use_mldsa65Seed == "1") and node.reality_mldsa65Seed or nil,
				minClientVer = "1.0.0"
			} or nil
		end
	end

	for index, value in ipairs(config.outbounds) do
		for k, v in pairs(config.outbounds[index]) do
			if k and k:find("_") == 1 then
				config.outbounds[index][k] = nil
			end
		end
	end

	return config
end

function gen_config(var)
	local flag = var["flag"]
	local node_id = var["node"]
	local server_host = var["server_host"]
	local server_port = var["server_port"]
	local tcp_proxy_way = var["tcp_proxy_way"] or "redirect"
	local redir_port = var["redir_port"]
	local local_socks_address = var["local_socks_address"] or "0.0.0.0"
	local local_socks_port = var["local_socks_port"]
	local local_socks_username = var["local_socks_username"]
	local local_socks_password = var["local_socks_password"]
	local local_http_address = var["local_http_address"] or "0.0.0.0"
	local local_http_port = var["local_http_port"]
	local local_http_username = var["local_http_username"]
	local local_http_password = var["local_http_password"]
	local dns_listen_port = var["dns_listen_port"]
	local direct_dns_listen_port = var["direct_dns_listen_port"]
	local dns_cache = var["dns_cache"]
	local direct_dns_port = var["direct_dns_port"]
	local direct_dns_udp_server = var["direct_dns_udp_server"]
	local direct_dns_tcp_server = var["direct_dns_tcp_server"]
	local direct_dns_doh = var["direct_dns_doh"]
	local bootstrap_dns_server = var["bootstrap_dns_server"]
	local direct_dns_query_strategy = var["direct_dns_query_strategy"]
	local direct_dns_client_ip = var["direct_dns_client_ip"]
	local remote_dns_udp_server = var["remote_dns_udp_server"]
	local remote_dns_udp_port = var["remote_dns_udp_port"]
	local remote_dns_tcp_server = var["remote_dns_tcp_server"]
	local remote_dns_tcp_port = var["remote_dns_tcp_port"]
	local remote_dns_doh = var["remote_dns_doh"]
	local remote_dns_client_ip = var["remote_dns_client_ip"]
	local remote_dns_fake = var["remote_dns_fake"]
	local remote_dns_query_strategy = var["remote_dns_query_strategy"]
	local dns_socks_address = var["dns_socks_address"]
	local dns_socks_port = var["dns_socks_port"]
	local loglevel = var["loglevel"] or "warning"
	local use_proxy_list = var["use_proxy_list"]
	local use_gfw_list = var["use_gfw_list"]
	local chn_list = var["chn_list"]
	local tcp_proxy_drop_ports = var["tcp_proxy_drop_ports"]
	local udp_proxy_drop_ports = var["udp_proxy_drop_ports"]
	local run_in_global = var["run_in_global"]
	NO_RUN = var["no_run"]
	fragment_table = nil
	noise_table = nil
	GLOBAL.DNS_SERVER = {}
	GLOBAL.DNS_HOSTNAME = {}
	GLOBAL.VPS_EXCLUDE = {}
	GLOBAL.SIDECAR_SINGBOX = {}
	GLOBAL.SIDECAR_BATCH = (not NO_RUN) and true or false

	local dns_domain_rules = {}
	local dns = nil
	local fakedns = nil
	local routing = nil
	local observatory = nil
	local burstObservatory = nil
	local strategy = nil
	local inbounds = {}
	local outbounds = {}
	local COMMON = {}

	local xray_settings = api.uci_get_c("@global_xray[0]") or {}

	if xray_settings.fragment == "1" then
		local lengths, delays = {}, {}
		api.trim(xray_settings.fragment_lengths or ""):gsub("[^,]+", function(w)
			w = w:gsub("%s+", "")
			if w ~= "" then lengths[#lengths+1] = w end
		end)
		api.trim(xray_settings.fragment_delays or ""):gsub("[^,]+", function(w)
			w = w:gsub("%s+", "")
			if w ~= "" then delays[#delays+1] = w end
		end)
		fragment_table = {
			type = "fragment",
			settings = {
				packets = (xray_settings.fragment_packets and xray_settings.fragment_packets ~= "") and xray_settings.fragment_packets or "tlshello",
				lengths = #lengths > 0 and lengths or {"3-5","6-8","10-20"},
				delays = #delays > 0 and delays or {"10-20"},
				maxSplit = (xray_settings.fragment_maxSplit and xray_settings.fragment_maxSplit ~= "") and xray_settings.fragment_maxSplit or "3-6"
			}
		}
	end

	if xray_settings.noise == "1" then
		local pkt = api.trim(xray_settings.noise_packet or "")
		if pkt == "" then pkt = "10-30" end
		local dly = api.trim(xray_settings.noise_delay or "")
		if dly == "" then dly = "10-20" end
		noise_table = {
			type = "noise",
			settings = {
				reset = 0,
				noise = {
					{
						rand = pkt:find("-", 1, true) and pkt or (tonumber(pkt) or "10-30"),
						delay = dly:find("-", 1, true) and dly or (tonumber(dly) or "10-20")
					}
				}
			}
		}
	end

	if node_id then
		local node = api.uci_get_c(node_id)
		local balancers = {}
		local rules = {}
		if node then
			if server_host and server_port then
				node.address = server_host
				node.port = server_port
			end
			if run_in_global and node.protocol == "_shunt" and api.get_cache_var("FAILOVER_SHUNT_NODE") == node_id then
				node.default_node = "socks_failover"
				node.default_fallback_nodes = nil
				node.default_proxy_tag = nil
			end
		end
		if local_socks_port then
			local inbound = {
				tag = "socks-in",
				listen = local_socks_address,
				port = tonumber(local_socks_port),
				protocol = "socks",
				settings = {auth = "noauth", udp = true},
				sniffing = {
					enabled = (xray_settings.sniffing_override_dest == "1") or (node and node.protocol == "_shunt") or false
				}
			}
			if inbound.sniffing.enabled == true then
				inbound.sniffing.destOverride = {"http", "tls", "quic"}
				inbound.sniffing.routeOnly = xray_settings.sniffing_override_dest ~= "1" or nil
				inbound.sniffing.domainsExcluded = xray_settings.sniffing_override_dest == "1" and get_domain_excluded() or nil
			end
			if local_socks_username and local_socks_password and local_socks_username ~= "" and local_socks_password ~= "" then
				inbound.settings.auth = "password"
				inbound.settings.accounts = {
					{
						user = local_socks_username,
						pass = local_socks_password
					}
				}
			end
			table.insert(inbounds, inbound)
		end
		if local_http_port then
			local inbound = {
				listen = local_http_address,
				port = tonumber(local_http_port),
				protocol = "http",
				settings = {allowTransparent = false}
			}
			if local_http_username and local_http_password and local_http_username ~= "" and local_http_password ~= "" then
				inbound.settings.accounts = {
					{
						user = local_http_username,
						pass = local_http_password
					}
				}
			end
			table.insert(inbounds, inbound)
		end


		function get_node_by_id(node_id)
			local section
			if type(node_id) == "table" then
				section = node_id
			elseif type(node_id) == "string" then
				if node_id == "" or node_id == "nil" then return nil end
				section = api.uci_get_c(node_id) or {}
			else
				return nil
			end
			if section[".type"] == "socks" then
				local use_auth = (section.enable_auth == "1" and section.username and section.username ~= "" and section.password and section.password ~= "")
				return {
					[".name"] = section[".name"],
					remarks = "socks[%s]" % section.port,
					type = "Xray",
					protocol = "socks",
					address = "127.0.0.1",
					port = section.port,
					username = use_auth and section.username or nil,
					password = use_auth and section.password or nil,
					transport = "raw",
					stream_security = "none"
				}
			end
			if section[".type"] == "nodes" then
				return api.clone(section)
			end
			return nil
		end

		function gen_loopback(outbound_tag, loopback_dst)
			if not outbound_tag or outbound_tag == "" then return nil end
			local inbound_tag = loopback_dst and "lo-to-" .. loopback_dst or outbound_tag .. "-lo"
			for _, o in ipairs(outbounds) do
				if o.tag == outbound_tag and o.protocol == "loopback" and o.settings.inboundTag == inbound_tag then return o end
			end
			local loopback_outbound = {
				protocol = "loopback",
				tag = outbound_tag,
				settings = { inboundTag = inbound_tag }
			}
			local insert_index = #outbounds + 1
			if outbound_tag == "default" then
				insert_index = 1
			end
			table.insert(outbounds, insert_index, loopback_outbound)
			return loopback_outbound
		end

		function gen_balancer(_node, loopback_tag)
			local balancer_id = _node[".name"]
			local balancer_tag = "balancer-" .. balancer_id
			local loopback_dst = balancer_id -- route destination for the loopback outbound
			if not loopback_tag or loopback_tag == "" then loopback_tag = balancer_id end
			-- existing balancer
			for _, v in ipairs(balancers) do
				if v.tag == balancer_tag then
					local loopback_outbound = gen_loopback(loopback_tag, loopback_dst)
					return balancer_tag, loopback_outbound
				end
			end
			-- new balancer
			local blc_nodes
			if _node.node_add_mode and _node.node_add_mode == "batch" then
				blc_nodes = api.get_batch_nodes(_node)
			else
				blc_nodes = _node.balancing_node
			end

			if not NO_RUN and run_in_global then
				api.log("  - 加载 Xray 负载均衡 节点【" .. (_node.remarks or "") .. "】，子节点数量：" .. #(blc_nodes or {}))
			end

			local valid_nodes = {}
			local valid_node_tags = {}
			for i = 1, #(blc_nodes or {}) do
				local blc_node_id = blc_nodes[i]
				local blc_node_tag = "blc-" .. blc_node_id
				local outboundTag
				for _, outbound in ipairs(outbounds) do
					if string.sub(outbound.tag, 1, #blc_node_tag) == blc_node_tag then
						outboundTag = outbound.tag
						break
					end
				end
				if not outboundTag then
					outboundTag = gen_outbound_get_tag(flag, blc_node_id, blc_node_tag, { fragment = xray_settings.fragment == "1" or nil, noise = xray_settings.noise == "1" or nil })
				end
				-- 每个成员标签只保留一次，复用已有出站时也需要去重。
				if outboundTag and not valid_node_tags[outboundTag] then
					valid_node_tags[outboundTag] = true
					valid_nodes[#valid_nodes + 1] = outboundTag
				end
				-- Check if balancing node duplicates fallback node
				if _node.fallback_node == blc_node_id then
					_node.fallback_node = nil
				end
			end
			if #valid_nodes == 0 then return nil end

			-- fallback node
			local fallback_node_id = _node.fallback_node
			fallback_node_id = (fallback_node_id and fallback_node_id ~= "") and fallback_node_id or nil
			local fallback_node_tag = (fallback_node_id == "_direct") and "direct" or "blackhole"
			if fallback_node_id and fallback_node_id ~= "_direct" then
				local is_new_node = true
				for _, outbound in ipairs(outbounds) do
					if string.sub(outbound.tag, 1, #fallback_node_id) == fallback_node_id then
						is_new_node = false
						fallback_node_tag = outbound.tag
						break
					end
				end
				if is_new_node then
					local fallback_node = get_node_by_id(fallback_node_id)
					if fallback_node then
						if fallback_node.protocol ~= "_balancing" then
							local outboundTag = gen_outbound_get_tag(flag, fallback_node, fallback_node_id, { fragment = xray_settings.fragment == "1" or nil, noise = xray_settings.noise == "1" or nil })
							if outboundTag then
								fallback_node_tag = outboundTag
							end
						else
							if gen_balancer(fallback_node) then
								fallback_node_tag = fallback_node_id
							end
						end
					end
				end
			end
			local max_rtt_sec = math.max(1, tonumber(_node.maxRTT) or 3)
			if _node.balancingStrategy == "leastLoad" then
				strategy = {
					type = _node.balancingStrategy,
					settings = {
						expected = math.max(2, tonumber(_node.expected) or 2),
						maxRTT = max_rtt_sec .. "s",
						tolerance = (function(t)
							t = math.max(1, tonumber(t) or 10)
							if t > 100 then t = 100 end
							return t / 100
						end)(_node.tolerance)
					}
				}
			else
				strategy = { type = _node.balancingStrategy or "random" }
			end
			table.insert(balancers, {
				tag = balancer_tag,
				selector = api.clone(valid_nodes),
				fallbackTag = fallback_node_tag,
				strategy = strategy
			})
			if _node.balancingStrategy == "leastPing" or _node.balancingStrategy == "leastLoad" or fallback_node_tag then
				local t = api.format_go_time(_node.probeInterval)
				if t == "0s" then
					t = "60s"
				elseif not t:find("[hm]") and tonumber(t:match("%d+")) < 10 then
					t = "10s"
				end
				local auto_probe_url = api.get_probe_url()
				if _node.balancingStrategy == "leastLoad" then
					burstObservatory = burstObservatory or {
						subjectSelector = { "blc-" },
						pingConfig = {
							destination = auto_probe_url,
							interval = t,
							sampling = 3,
							timeout = math.max(5, max_rtt_sec + 2) .. "s"
						}
					}
				else
					observatory = observatory or {
						subjectSelector = { "blc-" },
						probeUrl = auto_probe_url,
						probeInterval = t,
						enableConcurrency = true
					}
				end
			end
			local loopback_outbound = gen_loopback(loopback_tag, loopback_dst)
			local inbound_tag = loopback_outbound.settings.inboundTag
			table.insert(rules, { inboundTag = { inbound_tag }, balancerTag = balancer_tag })
			return balancer_tag, loopback_outbound
		end

		function set_outbound_detour(node, outbound, outbounds_table)
			if not node or not outbound or not outbounds_table then return nil end
			local default_outTag = outbound.tag
			local last_insert_outbound

			if node.chain_proxy == "1" and node.preproxy_node then
				if outbound["_flag_proxy_tag"] then
					--Ignore
				else
					local preproxy_node = get_node_by_id(node.preproxy_node)
					if preproxy_node then
						local preproxy_outbound, exist
						if preproxy_node.protocol == "_balancing" then
							local balancer_tag, loopback_outbound = gen_balancer(preproxy_node)
							if loopback_outbound then
								preproxy_outbound = loopback_outbound
								exist = true
							end
						else
							preproxy_outbound = gen_outbound(node[".name"], preproxy_node)
						end
						if preproxy_outbound then
							outbound.tag = preproxy_outbound.tag .. " -> " .. outbound.tag
							outbound.streamSettings = outbound.streamSettings or {}
							outbound.streamSettings.sockopt = outbound.streamSettings.sockopt or {}
							outbound.streamSettings.sockopt.dialerProxy = preproxy_outbound.tag
							if not exist then
								last_insert_outbound = preproxy_outbound
							end
							default_outTag = outbound.tag
						end
					end
				end
			end
			if node.chain_proxy == "2" and node.to_node then
				local to_node = get_node_by_id(node.to_node)
				if to_node then
					-- Landing Node not support use special node.
					if to_node.protocol and to_node.protocol:find("^_") then
						to_node = nil
					end
				end
				if to_node then
					local to_outbound
					if to_node.type ~= "Xray" then
						local in_tag = "inbound_" .. to_node[".name"] .. "_" .. tostring(outbound.tag)
						local new_port = api.get_new_port()
						table.insert(inbounds, {
							tag = in_tag,
							listen = "127.0.0.1",
							port = new_port,
							protocol = "tunnel",
							settings = {allowedNetwork = "tcp,udp", rewriteAddress = to_node.address, rewritePort = tonumber(to_node.port)}
						})
						if to_node.tls_serverName == nil then
							to_node.tls_serverName = to_node.address
						end
						to_node.address = "127.0.0.1"
						to_node.port = new_port
						table.insert(rules, 1, {
							inboundTag = {in_tag},
							outboundTag = outbound.tag
						})
						to_outbound = gen_outbound(node[".name"], to_node, to_node[".name"], {
							tag = to_node[".name"],
						})
					else
						to_outbound = gen_outbound(node[".name"], to_node)
					end
					if to_outbound then
						to_outbound.tag = outbound.tag .. " -> " .. to_outbound.tag
						if to_node.type == "Xray" then
							to_outbound.streamSettings = to_outbound.streamSettings or {}
							to_outbound.streamSettings.sockopt = to_outbound.streamSettings.sockopt or {}
							to_outbound.streamSettings.sockopt.dialerProxy = outbound.tag
						end
						table.insert(outbounds_table, to_outbound)
						default_outTag = to_outbound.tag
					end
				end
			end
			if node.chain_proxy == "3" and node.outbound_iface then
				if outbound.streamSettings and outbound.streamSettings.sockopt then
					outbound.streamSettings.sockopt.interface = node.outbound_iface
				end
			end
			return default_outTag, last_insert_outbound
		end

		function gen_outbound_get_tag(flag, node_id, tag, proxy_table)
			if not node_id or node_id == "" or node_id == "nil" then return nil end
			local node = get_node_by_id(node_id)
			if node then
				if not tag then tag = node[".name"] end
				if type(proxy_table) == "table" and (proxy_table.chain_proxy == "1" or proxy_table.chain_proxy == "2") then
					node.chain_proxy = proxy_table.chain_proxy
					node.preproxy_node = proxy_table.chain_proxy == "1" and proxy_table.preproxy_node
					node.to_node = proxy_table.chain_proxy == "2" and proxy_table.to_node
					proxy_table.chain_proxy = nil
					proxy_table.preproxy_node = nil
					proxy_table.to_node = nil
				end
				local outbound, has_add_outbound
				for _, _outbound in ipairs(outbounds) do
					-- Avoid generating duplicate nested processes
					if _outbound["_flag_proxy_tag"] and _outbound["_flag_proxy_tag"]:find("socks <- " .. node[".name"], 1, true) then
						outbound = api.clone(_outbound)
						outbound.tag = tag
						break
					end
				end
				if node.protocol == "_balancing" then
					local balancer_tag, loopback_outbound = gen_balancer(node, tag)
					if loopback_outbound then
						outbound = loopback_outbound
						node[".name"] = outbound.tag
						has_add_outbound = true
					end
				elseif node.protocol == "_iface" then
					if node.iface then
						outbound = {
							tag = tag,
							protocol = "freedom",
							streamSettings = {
								sockopt = {
									mark = 255,
									interface = node.iface
								}
							},
							settings = {
								finalRules = {{ action = "allow" }}
							}
						}
						sys.call(string.format("mkdir -p %s && touch %s/%s", api.TMP_IFACE_PATH, api.TMP_IFACE_PATH, node.iface))
					end
				end
				if not outbound then
					outbound = gen_outbound(flag, node, tag, proxy_table)
				end
				if outbound then
					local default_outbound_tag, last_insert_outbound = set_outbound_detour(node, outbound, outbounds)
					if not has_add_outbound then
						local insert_index = #outbounds + 1
						if tag == "default" then
							insert_index = 1
						end
						table.insert(outbounds, insert_index, outbound)
					end
					if last_insert_outbound then
						table.insert(outbounds, last_insert_outbound)
					end
					return default_outbound_tag
				end
			end
		end

		if node and node.protocol == "_shunt" then
			inner_fakedns = node.fakedns or "0"
			local simple_util = require "luci.passwall.util_simple_shunt"
			local spl_res = simple_util.build_xray_simple({
				flag = flag,
				node = node,
				outbounds = outbounds,
				balancers = balancers,
				rules = rules,
				dns_domain_rules = dns_domain_rules,
				get_node_by_id = get_node_by_id,
				gen_outbound_get_tag = gen_outbound_get_tag,
				gen_loopback = gen_loopback,
				xray_settings = xray_settings,
				redir_port = redir_port,
				local_socks_port = local_socks_port,
				tcp_proxy_drop_ports = tcp_proxy_drop_ports,
				udp_proxy_drop_ports = udp_proxy_drop_ports,
				no_run = NO_RUN,
				run_in_global = run_in_global,
			})
			COMMON.default_outbound_tag = spl_res.default_outbound_tag
			if spl_res.default_fakedns then
				remote_dns_fake = true
			end
			if spl_res.need_observatory then
				local selectors = spl_res.obs_selectors or { "spln-" }
				if burstObservatory then
					for _, sel in ipairs(selectors) do
						if not api.is_exist(burstObservatory.subjectSelector, sel) then
							table.insert(burstObservatory.subjectSelector, sel)
						end
					end
				elseif observatory then
					for _, sel in ipairs(selectors) do
						if not api.is_exist(observatory.subjectSelector, sel) then
							table.insert(observatory.subjectSelector, sel)
						end
					end
				else
					observatory = {
						subjectSelector = selectors,
						probeUrl = spl_res.health_url,
						probeInterval = spl_res.health_interval,
						enableConcurrency = true,
					}
				end
			end
			if spl_res.default_outbound_tag then
				local def_rule = {
					ruleTag = "default",
					outboundTag = spl_res.default_outbound_tag,
				}
				if (node.domainStrategy or "IPIfNonMatch") == "IPIfNonMatch" then
					def_rule.port = "1-65535"
				else
					def_rule.network = "tcp,udp"
				end
				table.insert(rules, def_rule)
			end
			routing = {
				domainStrategy = node.domainStrategy or "IPIfNonMatch",
				domainMatcher = node.domainMatcher or "hybrid",
				balancers = #balancers > 0 and balancers or nil,
				rules = rules,
			}
		else
			COMMON.default_outbound_tag = gen_outbound_get_tag(flag, node or node_id, nil, {
				fragment = xray_settings.fragment == "1" or nil,
				noise = xray_settings.noise == "1" or nil,
			})
			if COMMON.default_outbound_tag then
				routing = {
					domainStrategy = "AsIs",
					domainMatcher = "hybrid",
					balancers = #balancers > 0 and balancers or nil,
					rules = rules
				}
				table.insert(routing.rules, {
					ruleTag = "default",
					network = "tcp,udp",
					outboundTag = COMMON.default_outbound_tag
				})
			end
		end

		if redir_port then
			local inbound = {
				port = tonumber(redir_port),
				protocol = "tunnel",
				settings = {allowedNetwork = "tcp,udp", followRedirect = true},
				streamSettings = {sockopt = {tproxy = "tproxy"}},
				sniffing = {
					enabled = xray_settings.sniffing_override_dest == "1" or (node and node.protocol == "_shunt") or false
				}
			}
			if inbound.sniffing.enabled == true then
				inbound.sniffing.destOverride = {"http", "tls", "quic"}
				inbound.sniffing.metadataOnly = false
				inbound.sniffing.routeOnly = xray_settings.sniffing_override_dest ~= "1" or nil
				inbound.sniffing.domainsExcluded = xray_settings.sniffing_override_dest == "1" and get_domain_excluded() or nil
			end
			if remote_dns_fake or inner_fakedns == "1" then
				inbound.sniffing.enabled = true
				if not inbound.sniffing.destOverride then
					inbound.sniffing.destOverride = {"fakedns"}
					inbound.sniffing.metadataOnly = true
				else
					table.insert(inbound.sniffing.destOverride, "fakedns")
					inbound.sniffing.metadataOnly = false
				end
			end

			local tcp_inbound = api.clone(inbound)
			tcp_inbound.tag = "tcp_redir"
			tcp_inbound.settings.allowedNetwork = "tcp"
			tcp_inbound.streamSettings.sockopt.tproxy = tcp_proxy_way
			table.insert(inbounds, tcp_inbound)

			local udp_inbound = api.clone(inbound)
			udp_inbound.tag = "udp_redir"
			udp_inbound.settings.allowedNetwork = "udp"
			table.insert(inbounds, udp_inbound)
		end
	end

	local node_dns = {}
	for i, v in pairs(GLOBAL.DNS_SERVER) do
		table.insert(node_dns, {
			server = v,
			outboundTag = "direct"
		})
	end

	if (remote_dns_udp_server and remote_dns_udp_port) or (remote_dns_tcp_server and remote_dns_tcp_port) or remote_dns_doh or direct_dns_doh or direct_dns_listen_port or #node_dns > 0 then
		if not routing then
			routing = {
				domainStrategy = "IPOnDemand",
				rules = {}
			}
		end

		dns = {
			tag = "dns-global",
			hosts = {},
			disableCache = (dns_cache and dns_cache == "0") and true or false,
			disableFallback = true,
			disableFallbackIfMatch = true,
			servers = {},
			clientIp = (remote_dns_client_ip and remote_dns_client_ip ~= "") and remote_dns_client_ip or nil,
			queryStrategy = "UseIP",
			useSystemHosts = true
		}

		-- Block commercial private HTTPDNS scheduling domains ahead of user DNS Overrides (user overrides below can overwrite if needed)
		if dns_listen_port and (api.uci_get_c("@global[0]", "dns_redirect") or "1") == "1" and not api.is_returnhome_mode() then
			local ok_su, simple_util = pcall(require, "luci.passwall.util_simple_shunt")
			if ok_su and simple_util and simple_util.PRIVATE_HTTPDNS_DOMAINS then
				for _, hd in ipairs(simple_util.PRIVATE_HTTPDNS_DOMAINS) do
					dns.hosts["full:" .. hd] = "0.0.0.0"
				end
			end
		end

		-- Apply user per-domain DNS Overrides in Xray DNS
		do
			local ok_su, simple_util = pcall(require, "luci.passwall.util_simple_shunt")
			local raw_ov = api.uci_get_c("@global[0]", "dns_overrides")
			if ok_su and simple_util and simple_util.parse_dns_overrides and raw_ov and raw_ov ~= "" then
				local ov = simple_util.parse_dns_overrides(raw_ov)
				if ov and ov.active_count > 0 then
					for hn, hips in pairs(ov.hosts_exact or {}) do
						dns.hosts["full:" .. hn] = hips
					end
					for idx, e in ipairs(ov.entries) do
						if e.kind == "rcode" then
							for _, d in ipairs(e.exact) do dns.hosts["full:" .. d] = "0.0.0.0" end
							for _, d in ipairs(e.suffix) do dns.hosts["domain:" .. d] = "0.0.0.0" end
						elseif e.kind == "hosts_suffix" then
							local val = (#e.ips == 1) and e.ips[1] or e.ips
							for _, d in ipairs(e.exact) do dns.hosts["full:" .. d] = val end
							for _, d in ipairs(e.suffix) do dns.hosts["domain:" .. d] = val end
						elseif e.kind == "server" and (e.proto == "udp" or e.proto == "tcp" or e.proto == "https") then
							local doms = {}
							for _, d in ipairs(e.exact) do doms[#doms + 1] = "full:" .. d end
							for _, d in ipairs(e.suffix) do doms[#doms + 1] = "domain:" .. d end
							if #doms > 0 then
								local addr = e.host
								if e.proto == "https" then
									addr = string.format("https://%s:%d%s", e.host, e.port or 443, e.path or "/dns-query")
								elseif e.proto == "tcp" then
									addr = "tcp://" .. e.host
								end
								local ov_tag = "dns-ov-xr-" .. tostring(idx)
								table.insert(dns.servers, {
									tag = ov_tag,
									address = addr,
									port = e.port or 53,
									domains = doms,
									finalQuery = true,
								})
								local out_t = (e.via == "proxy" and COMMON.default_outbound_tag and COMMON.default_outbound_tag ~= "block") and COMMON.default_outbound_tag or "direct"
								table.insert(routing.rules, 1, {
									inboundTag = { ov_tag },
									outboundTag = out_t,
								})
							end
						end
					end
				end
			end
		end

		local _direct_dns = {}
		local has_direct_bootstrap = false
		local has_remote_bootstrap_host = nil

		direct_dns_udp_server = (direct_dns_udp_server and direct_dns_udp_server ~= "") and direct_dns_udp_server or nil

		if direct_dns_udp_server or direct_dns_tcp_server or direct_dns_doh then
			_direct_dns.tag = "dns-global-direct"
			_direct_dns.queryStrategy = (direct_dns_query_strategy and direct_dns_query_strategy ~= "") and direct_dns_query_strategy or "UseIP"

			if direct_dns_doh then
				if direct_dns_client_ip and direct_dns_client_ip ~= "" then
					_direct_dns.clientIp = direct_dns_client_ip
				end
				local _d = api.parseDoH(direct_dns_doh)
				if _d then
					_direct_dns.address = _d.url
					_direct_dns.port = _d.port or 443
					local boot_doms = {}
					if not api.is_ip(_d.hostname) and api.datatypes.hostname(_d.hostname) then
						local dip = _d.hostip or KNOWN_DOH_IPS[_d.hostname:lower()]
						if dip then
							dns.hosts[_d.hostname] = dip
						else
							boot_doms[#boot_doms + 1] = "full:" .. _d.hostname
						end
					end
					for _, nd in ipairs(get_system_ntp_domains()) do
						boot_doms[#boot_doms + 1] = "full:" .. nd
					end
					if #boot_doms > 0 then
						local def_boot = api.is_returnhome_mode() and "1.1.1.1" or "223.5.5.5"
						local boot_raw = (bootstrap_dns_server and bootstrap_dns_server ~= "") and bootstrap_dns_server or def_boot
						local boot_addr, boot_port = boot_raw:match("^([^#]+)#(%d+)$")
						if not boot_addr then boot_addr, boot_port = boot_raw, "53" end
						if boot_addr:find("^127%.") or boot_addr == "::1" or boot_addr == "0.0.0.0" then boot_addr, boot_port = def_boot, "53" end
						table.insert(dns.servers, 1, {
							tag = "dns-direct-bootstrap",
							address = boot_addr,
							port = tonumber(boot_port) or 53,
							domains = boot_doms,
							finalQuery = true,
						})
						has_direct_bootstrap = true
					end
				end
			elseif direct_dns_udp_server then
				local port = tonumber(direct_dns_port) or 53
				_direct_dns.port = port
				_direct_dns.address = direct_dns_udp_server
			elseif direct_dns_tcp_server then
				if api.is_ipv6(direct_dns_tcp_server) then
					direct_dns_tcp_server = api.get_ipv6_full(direct_dns_tcp_server)
				end
				local port = tonumber(direct_dns_port) or 53
				_direct_dns.address = "tcp://" .. direct_dns_tcp_server .. ":" .. port
				_direct_dns.port = port
			end

			if COMMON.default_outbound_tag == "direct" or (direct_dns_listen_port and not dns_listen_port) then
				table.insert(dns.servers, _direct_dns)
			end
		end
		if dns_listen_port and next(_direct_dns) then
			local domain = {}
			local nodes_domain_text = sys.exec([[uci show passwall | sed -n "s/.*\.\(address\|download_address\)='\([^']*\)'/\2/p" | sort -u]])
			string.gsub(nodes_domain_text, '[^' .. "\r\n" .. ']+', function(w)
				w = (w or ""):lower()
				if not api.vps_domain_exclude(w) and api.datatypes.hostname(w) and not GLOBAL.VPS_EXCLUDE[w] then
					table.insert(domain, "full:" .. w)
				end
			end)
			if #domain > 0 then
				table.insert(dns_domain_rules, 1, {
					shunt_rule_name = "logic-vpslist",
					outboundTag = "direct",
					domain = domain
				})
			end
		end

		local _remote_dns = {}

		if remote_dns_udp_server then
			_remote_dns.address = remote_dns_udp_server
			_remote_dns.port = tonumber(remote_dns_udp_port) or 53

		elseif remote_dns_tcp_server then
			if api.is_ipv6(remote_dns_tcp_server) then
				remote_dns_tcp_server = api.get_ipv6_full(remote_dns_tcp_server)
			end
			_remote_dns.address = "tcp://" .. remote_dns_tcp_server .. ":" .. (tonumber(remote_dns_tcp_port) or 53)
			_remote_dns.port = tonumber(remote_dns_tcp_port) or 53

		elseif remote_dns_doh then
			local _a = api.parseDoH(remote_dns_doh)
			if _a then
				_remote_dns.address = _a.url
				_remote_dns.port = _a.port or 443

				if not api.is_ip(_a.hostname) and api.datatypes.hostname(_a.hostname) then
					local rip = _a.hostip or KNOWN_DOH_IPS[_a.hostname:lower()]
					if rip then
						dns.hosts[_a.hostname] = rip
					elseif not api.is_local_ip(_a.hostname) then
						has_remote_bootstrap_host = _a.hostname
					else
						GLOBAL.DNS_HOSTNAME[_a.hostname] = true
					end
				end
			end
		end

		if next(_remote_dns) then
			-- _remote_dns.tag = "dns-global-remote"
			_remote_dns.queryStrategy = (remote_dns_query_strategy and remote_dns_query_strategy ~= "") and remote_dns_query_strategy or "UseIPv4"
			if not ((COMMON.default_outbound_tag == "direct" or (direct_dns_listen_port and not dns_listen_port)) and next(_direct_dns)) then
				table.insert(dns.servers, _remote_dns)
			end
		end

		local _remote_fakedns = {
			--tag = "dns-global-remote-fakedns",
			address = "fakedns",
		}

		if remote_dns_fake or inner_fakedns == "1" then
			fakedns = {}
			local fakedns4 = {
				ipPool = "198.18.0.0/16",
				poolSize = 65535
			}
			local fakedns6 = {
				ipPool = "2001:2::/48",
				poolSize = 65535
			}
			if remote_dns_query_strategy == "UseIP" then
				table.insert(fakedns, fakedns4)
				table.insert(fakedns, fakedns6)
			elseif remote_dns_query_strategy == "UseIPv4" then
				table.insert(fakedns, fakedns4)
			elseif remote_dns_query_strategy == "UseIPv6" then
				table.insert(fakedns, fakedns6)
			end
			if remote_dns_fake then
				table.insert(dns.servers, 1, _remote_fakedns)
			end
		end

		local dns_outbound_tag = "direct"
		if dns_socks_address and dns_socks_port then
			dns_outbound_tag = "out"
			table.insert(outbounds, 1, {
				tag = dns_outbound_tag,
				protocol = "socks",
				streamSettings = {
					method = "raw",
					security = "none",
					sockopt = {
						mark = 255
					}
				},
				settings = {
					address = dns_socks_address,
					port = tonumber(dns_socks_port)
				}
			})
		else
			if COMMON.default_outbound_tag then
				dns_outbound_tag = COMMON.default_outbound_tag
			end
		end

		local dns_rule_position = 1
		local remote_dns_outbound
		local effective_dns_port = dns_listen_port or direct_dns_listen_port
		if effective_dns_port then
			table.insert(inbounds, {
				listen = "127.0.0.1",
				port = tonumber(effective_dns_port),
				protocol = "tunnel",
				tag = "dns-in",
				settings = {
					allowedNetwork = "tcp,udp"
				}
			})

			-- remote/direct dns outbound
			local chn_list = api.uci_get_c("@global[0]", "chn_list") or "direct"
			local is_rh = api.is_returnhome_mode()
			local dialer_tag = (not dns_listen_port) and "direct" or ((dns_outbound_tag ~= "blackhole") and dns_outbound_tag or "direct")
			local rw_addr
			if is_rh then
				rw_addr = (dialer_tag == "direct") and "1.1.1.1" or "223.5.5.5"
			else
				rw_addr = (not dns_listen_port or dialer_tag == "direct" or chn_list == "proxy") and "223.5.5.5" or "8.8.8.8"
			end
			remote_dns_outbound = {
				tag = "dns-out",
				protocol = "dns",
				streamSettings = dialer_tag and {
					sockopt = { dialerProxy = dialer_tag }
				} or nil,
				settings = {
					rewriteAddress = rw_addr,
					rewritePort = 53,
					rewriteNetwork = "tcp",
					rules = {}
				}
			}

			table.insert(routing.rules, 1, {
				inboundTag = {
					"dns-in"
				},
				outboundTag = "dns-out"
			})
			dns_rule_position = dns_rule_position + 1
		end

		if has_remote_bootstrap_host then
			local boot_out_tag = dns_outbound_tag
			if not boot_out_tag or boot_out_tag == "direct" or boot_out_tag == "blackhole" then
				if dns_domain_rules then
					for _, r in ipairs(dns_domain_rules) do
						if r.outboundTag and r.outboundTag ~= "direct" and r.outboundTag ~= "blackhole" then
							boot_out_tag = r.outboundTag
							break
						end
					end
				end
			end
			if boot_out_tag and boot_out_tag ~= "direct" and boot_out_tag ~= "blackhole" then
				table.insert(dns.servers, 1, {
					tag = "dns-remote-bootstrap",
					address = api.is_returnhome_mode() and "tcp://223.5.5.5:53" or "tcp://1.1.1.1:53",
					port = 53,
					domains = { "full:" .. has_remote_bootstrap_host },
					finalQuery = true,
				})
				table.insert(routing.rules, dns_rule_position, {
					inboundTag = { "dns-remote-bootstrap" },
					outboundTag = boot_out_tag
				})
				dns_rule_position = dns_rule_position + 1
			else
				GLOBAL.DNS_HOSTNAME[has_remote_bootstrap_host] = true
			end
		end

		if has_direct_bootstrap then
			table.insert(routing.rules, dns_rule_position, {
				inboundTag = { "dns-direct-bootstrap" },
				outboundTag = "direct"
			})
			dns_rule_position = dns_rule_position + 1
		end

		if _direct_dns.address then
			table.insert(routing.rules, dns_rule_position, {
				inboundTag = {
					"dns-global-direct"
				},
				outboundTag = "direct"
			})
			dns_rule_position = dns_rule_position + 1
		end

		--按分流顺序DNS
		local remote_dns_out_rules = {}
		if dns_domain_rules and #dns_domain_rules > 0 then
			for index, value in ipairs(dns_domain_rules) do
				if value.domain and value.outboundTag then
					local dns_server = nil
					if value.outboundTag == "direct" and _direct_dns.address then
						dns_server = api.clone(_direct_dns)
					else
						if value.fakedns then
							dns_server = api.clone(_remote_fakedns)
						else
							dns_server = api.clone(_remote_dns)
						end
					end
					local outboundTag
					if dns_server then
						if not api.is_local_ip(dns_server.address) or value.outboundTag == "blackhole" then
							outboundTag = value.outboundTag
						else
							outboundTag = "direct" --dns为本地ip，走直连
						end
					end
					--[[
					local dns_block_mode = "host"
					if dns_block_mode == "host" and outboundTag == "blackhole" then
						for d_i, d_k in ipairs(value.domain) do
							dns.hosts[d_k] = "0.0.0.0"
						end
						dns_server = nil
					end
					]]--

					-- remote dns outbound rules
					if value.outboundTag == "blackhole" then
						table.insert(remote_dns_out_rules, {
							action = "return",
							rCode = 0,
							domain = api.clone(value.domain)
						})
					else
						table.insert(remote_dns_out_rules, {
							action = "hijack",
							qType = "1,28",
							domain = api.clone(value.domain)
						})
					end

					if dns_server then
						--dns_server.finalQuery = true
						dns_server.domains = value.domain
						if value.shunt_rule_name then
							dns_server.tag = "dns-in-" .. value.shunt_rule_name
							if value.shunt_rule_name == "logic-vpslist" then
								dns_server.finalQuery = true
								dns_server.disableCache = false
								dns_server.serveStale = true
								dns_server.serveExpiredTTL = 30
							end
						end
						table.insert(dns.servers, dns_server)
						table.insert(routing.rules, dns_rule_position, {
							inboundTag = { dns_server.tag },
							outboundTag = outboundTag
						})
						dns_rule_position = dns_rule_position + 1
					end
				end
			end
		end

		local _outboundTag
		if _remote_dns.address and not api.is_local_ip(_remote_dns.address) or dns_outbound_tag == "blackhole" then --dns为本地ip，不走代理
			_outboundTag = dns_outbound_tag
		else
			_outboundTag = "direct"
		end
		table.insert(routing.rules, dns_rule_position, {
			inboundTag = { "dns-global" },
			outboundTag = _outboundTag
		})
		dns_rule_position = dns_rule_position + 1

		local default_rule_index = nil
		for index, value in ipairs(routing.rules) do
			if value.ruleTag == "default" then
				default_rule_index = index
				break
			end
		end
		if default_rule_index then
			local default_rule = api.clone(routing.rules[default_rule_index])
			table.remove(routing.rules, default_rule_index)
			if redir_port then
				table.insert(routing.rules, 1, {
					type = "field",
					network = "udp",
					port = "123",
					outboundTag = "direct",
				})
				local _cur_node = node_id and api.uci_get_c(node_id) or nil
				if (not _cur_node or _cur_node.protocol ~= "_shunt") and not api.is_returnhome_mode()
					and default_rule.outboundTag ~= "direct" and default_rule.outboundTag ~= "blackhole" then
					local ok_su, simple_util = pcall(require, "luci.passwall.util_simple_shunt")
					table.insert(routing.rules, {
						type = "field",
						protocol = { "bittorrent" },
						outboundTag = "direct",
					})
					if ok_su and simple_util and simple_util.PUBLIC_BT_TRACKER_SUFFIXES then
						local xr_tr = {}
						for _, ts in ipairs(simple_util.PUBLIC_BT_TRACKER_SUFFIXES) do
							xr_tr[#xr_tr + 1] = "domain:" .. ts
						end
						table.insert(routing.rules, {
							type = "field",
							domain = xr_tr,
							outboundTag = "direct",
						})
					end
				end
			end
			table.insert(routing.rules, default_rule)
		end

		local dns_hosts_len = 0
		for key, value in pairs(dns.hosts) do
			dns_hosts_len = dns_hosts_len + 1
		end

		if dns_hosts_len == 0 then
			dns.hosts = nil
		end

		if not direct_dns_doh and dns_listen_port then
			for _, nd in ipairs(get_system_ntp_domains()) do
				GLOBAL.DNS_HOSTNAME[nd] = true
			end
		end

		-- remote dns outbound
		if remote_dns_outbound then
			if remote_dns_outbound.settings.rules then
				if dns_listen_port then
					table.insert(remote_dns_out_rules, 1, {
						action = "return",
						rCode = 3,
						domain = { "domain:use-application-dns.net", "domain:_dns.resolver.arpa" }
					})
				end
				table.insert(remote_dns_out_rules, {
					action = "hijack",
					qType = "1,28"
				})
				table.insert(remote_dns_out_rules, {
					action = "direct"
				})
				remote_dns_outbound.settings.rules = remote_dns_out_rules
			end
			table.insert(outbounds, remote_dns_outbound)
		end

		-- 自定义节点 DNS
		if #node_dns > 0 and #dns.servers < 1 then
			dns.servers = { "localhost" }
		end
		local idx = dns_listen_port and 2 or 1
		for i = #node_dns, 1, -1 do
			local value = node_dns[i]
			table.insert(routing.rules, idx, {
				inboundTag = {
					value.server.tag
				},
				outboundTag = value.outboundTag,
			})
			table.insert(dns.servers, 2, value.server)
		end
		if next(GLOBAL.DNS_HOSTNAME) then
			local hostname = {}
			for line, _ in pairs(GLOBAL.DNS_HOSTNAME) do
				table.insert(hostname, line:find("^full:") and line or ("full:" .. line))
			end
			local new_dns_server = next(_direct_dns) and api.clone(_direct_dns) or { address = "localhost" }
			new_dns_server.tag = "dns-in-bootstrap"
			new_dns_server.domains = hostname
			new_dns_server.finalQuery = true
			table.insert(dns.servers, 1, new_dns_server)
			table.insert(routing.rules, idx, {
				inboundTag = { "dns-in-bootstrap" },
				outboundTag = "direct"
			})
		end
	end

	if inbounds or outbounds then
		local config = {
			env = { XRAY_LOCATION_ASSET = api.CACHE_PATH .. "/geodata" },
			log = {
				-- error = string.format("/tmp/etc/passwall/%s.log", node[".name"]),
				loglevel = get_log_level(loglevel)
			},
			-- DNS
			dns = dns,
			fakedns = fakedns,
			-- 传入连接
			inbounds = inbounds,
			-- 传出连接
			outbounds = outbounds,
			-- 连接观测
			observatory = (not burstObservatory) and observatory or nil,
			burstObservatory = burstObservatory,
			-- 路由
			routing = routing,
			-- 本地策略
			policy = {
				levels = {
					[0] = {
						-- handshake = 4,
						-- connIdle = 300,
						-- uplinkOnly = 2,
						-- downlinkOnly = 5,
						bufferSize = xray_settings.buffer_size and tonumber(xray_settings.buffer_size) or nil,
						statsUserUplink = false,
						statsUserDownlink = false
					}
				},
				-- system = {
				--     statsInboundUplink = false,
				--     statsInboundDownlink = false
				-- }
			},
			version = {
				min = xray_min_version
			}
		}

		local direct_outbound = {
			protocol = "freedom",
			tag = "direct",
			settings = {
				finalRules = {{ action = "allow" }}
			},
			streamSettings = {
				sockopt = {
					mark = 255,
					domainStrategy = (direct_dns_query_strategy and direct_dns_query_strategy ~= "") and direct_dns_query_strategy or "UseIP"
				}
			}
		}
		if COMMON.default_outbound_tag == "direct" then
			table.insert(outbounds, 1, direct_outbound)
		else
			table.insert(outbounds, direct_outbound)
		end

		local blackhole_outbound = {
			protocol = "blackhole",
			tag = "blackhole"
		}
		if COMMON.default_outbound_tag == "blackhole" then
			table.insert(outbounds, 1, blackhole_outbound)
		else
			table.insert(outbounds, blackhole_outbound)
		end
		for index, value in ipairs(config.outbounds) do
			local pt = value.protocol
			local exclude = { blackhole=1, dns=1, freedom=1, loopback=1 }
			if not value["_flag_proxy_tag"] and value["_id"] and pt and not exclude[pt] and not NO_RUN then
				sys.call(string.format("echo '%s' >> %s", value["_id"], api.TMP_PATH .. "/direct_node_list"))
			end
			for k, v in pairs(config.outbounds[index]) do
				if k:find("_") == 1 then
					config.outbounds[index][k] = nil
				end
			end
		end
		if not NO_RUN and GLOBAL.SIDECAR_SINGBOX and #GLOBAL.SIDECAR_SINGBOX > 0 then
			local ok_sb, util_sb = pcall(require, "luci.passwall.util_sing-box")
			if ok_sb and util_sb and util_sb.gen_multi_socks_sidecar then
				local sc_json, sc_ids = util_sb.gen_multi_socks_sidecar(GLOBAL.SIDECAR_SINGBOX)
				if sc_json and sc_json ~= "" and sc_ids and #sc_ids > 0 then
					fs.mkdirr(api.TMP_PATH)
					local sc_file = string.format("%s/sidecar_singbox_%s.json", api.TMP_PATH, tostring(flag or "global"):gsub("[^%w_%-]", "_"))
					fs.writefile(sc_file, sc_json)
					for _, sid in ipairs(sc_ids) do
						sys.call(string.format("echo '%s' >> %s", sid, api.TMP_PATH .. "/direct_node_list"))
					end
					sys.call(string.format('/usr/share/passwall/app.sh run_sidecar "core=sing-box flag=%s config_file=%s" >/dev/null 2>&1',
						tostring(flag or "global"):gsub("[^%w_%-]", "_"), sc_file))
					api.log(string.format("  - [双核协同] 已合并拉起单实例 Sing-Box 附属桥接（承载 %d 个异构节点，零多进程内存膨胀）", #sc_ids))
				end
			end
		end
		return jsonc.stringify(config, 1)
	end
end

function gen_multi_socks_sidecar(entries)
	if type(entries) ~= "table" or #entries == 0 then
		return nil, nil
	end
	local prev_no_run = NO_RUN
	local prev_batch = GLOBAL.SIDECAR_BATCH
	NO_RUN = true
	GLOBAL.SIDECAR_BATCH = false
	local sc_inbounds, sc_outbounds, sc_rules, sc_ids = {}, {}, {}, {}
	for idx, ent in ipairs(entries) do
		local nsec = ent.node_id and api.uci_get_c(ent.node_id) or nil
		local prt = tonumber(ent.port)
		if nsec and prt and tostring(nsec.type or ""):lower() == "xray" then
			local in_tag = "sc-xr-in-" .. idx
			local out_tag = "sc-xr-out-" .. idx
			local ok_ob, ob = pcall(gen_outbound, "sidecar", api.clone(nsec), out_tag, { raw_tag = true })
			if ok_ob and ob then
				ob.tag = out_tag
				ob.streamSettings = ob.streamSettings or {}
				ob.streamSettings.sockopt = ob.streamSettings.sockopt or {}
				ob.streamSettings.sockopt.mark = 255
				ob.streamSettings.sockopt.dialerProxy = nil
				for k, _ in pairs(ob) do
					if k:sub(1, 1) == "_" then ob[k] = nil end
				end
				sc_inbounds[#sc_inbounds + 1] = {
					tag = in_tag,
					listen = "127.0.0.1",
					port = prt,
					protocol = "socks",
					settings = { udp = true, auth = "noauth" },
				}
				sc_outbounds[#sc_outbounds + 1] = ob
				sc_rules[#sc_rules + 1] = {
					type = "field",
					inboundTag = { in_tag },
					outboundTag = out_tag,
				}
				sc_ids[#sc_ids + 1] = ent.node_id
			end
		end
	end
	NO_RUN = prev_no_run
	GLOBAL.SIDECAR_BATCH = prev_batch
	if #sc_inbounds == 0 then return nil, nil end
	sc_outbounds[#sc_outbounds + 1] = {
		protocol = "freedom",
		tag = "direct",
		settings = { finalRules = { { action = "allow" } } },
		streamSettings = { sockopt = { mark = 255, domainStrategy = "UseIP" } },
	}
	local sc_cfg = {
		log = { loglevel = "none" },
		inbounds = sc_inbounds,
		outbounds = sc_outbounds,
		routing = {
			domainStrategy = "AsIs",
			rules = sc_rules,
		},
	}
	return jsonc.stringify(sc_cfg, 1), sc_ids
end

function gen_proto_config(var)
	local local_socks_address = var["local_socks_address"] or "0.0.0.0"
	local local_socks_port = var["local_socks_port"]
	local local_socks_username = var["local_socks_username"]
	local local_socks_password = var["local_socks_password"]
	local local_http_address = var["local_http_address"] or "0.0.0.0"
	local local_http_port = var["local_http_port"]
	local local_http_username = var["local_http_username"]
	local local_http_password = var["local_http_password"]
	local local_redir_port = var["local_redir_port"]
	local tcp_proxy_way = var["tcp_proxy_way"] or "redirect"
	local server_proto = var["server_proto"]
	local server_address = var["server_address"]
	local server_port = var["server_port"]
	local server_username = var["server_username"]
	local server_password = var["server_password"]
	local log_file = var["log_file"]

	local inbounds = {}
	local outbounds = {}
	local routing = nil

	if local_redir_port then
		table.insert(inbounds, {
			tag = "tcp_redir",
			port = tonumber(local_redir_port),
			protocol = "tunnel",
			settings = { allowedNetwork = "tcp", followRedirect = true },
			streamSettings = { sockopt = { tproxy = (tcp_proxy_way == "tproxy") and "tproxy" or "redirect" } },
		})
		table.insert(inbounds, {
			tag = "udp_redir",
			port = tonumber(local_redir_port),
			protocol = "tunnel",
			settings = { allowedNetwork = "udp", followRedirect = true },
			streamSettings = { sockopt = { tproxy = "tproxy" } },
		})
	end

	if local_socks_address and local_socks_port then
		local inbound = {
			listen = local_socks_address,
			port = tonumber(local_socks_port),
			protocol = "socks",
			settings = {
				udp = true,
				auth = "noauth"
			}
		}
		if local_socks_username and local_socks_password and local_socks_username ~= "" and local_socks_password ~= "" then
			inbound.settings.auth = "password"
			inbound.settings.accounts = {
				{
					user = local_socks_username,
					pass = local_socks_password
				}
			}
		end
		table.insert(inbounds, inbound)
	end

	if local_http_address and local_http_port then
		local inbound = {
			listen = local_http_address,
			port = tonumber(local_http_port),
			protocol = "http",
			settings = {
				allowTransparent = false
			}
		}
		if local_http_username and local_http_password and local_http_username ~= "" and local_http_password ~= "" then
			inbound.settings.accounts = {
				{
					user = local_http_username,
					pass = local_http_password
				}
			}
		end
		table.insert(inbounds, inbound)
	end

	if server_proto and server_proto ~= "nil" and server_address and server_address ~= "nil" and server_port and server_port ~= "nil" then
		local outbound = {
			tag = "out",
			protocol = server_proto,
			streamSettings = {
				method = "raw",
				security = "none",
				sockopt = { mark = 255 }
			},
			settings = {
				address = server_address,
				port = tonumber(server_port),
				user = (server_username and server_password and server_username ~= "" and server_password ~= "") and server_username or nil,
				pass = (server_username and server_password and server_username ~= "" and server_password ~= "") and server_password or nil
			}
		}
		table.insert(outbounds, outbound)
	end

	-- 额外传出连接
	table.insert(outbounds, {
		protocol = "freedom",
		tag = "direct",
		settings = {
			finalRules = {{ action = "allow" }}
		},
		streamSettings = {
			sockopt = { mark = 255 }
		}
	})

	local has_log = (log_file and log_file ~= "" and log_file ~= "/dev/null")
	local config = {
		log = {
			loglevel = has_log and "warning" or "none",
			error = has_log and log_file or nil,
		},
		-- 传入连接
		inbounds = inbounds,
		-- 传出连接
		outbounds = outbounds,
		-- 路由
		routing = routing,
		version = {
			min = xray_min_version
		}
	}
	return jsonc.stringify(config, 1)
end

_G.gen_config = gen_config
_G.gen_proto_config = gen_proto_config

if arg[1] then
	local func =_G[arg[1]]
	if func then
		local var = nil
		if arg[2] then
			var = jsonc.parse(arg[2])
		end
		local res = func(var)
		if res and res ~= "" then
			print(res)
		else
			os.exit(1)
		end
	end
end
