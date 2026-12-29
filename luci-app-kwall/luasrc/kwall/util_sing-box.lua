module("luci.kwall.util_sing-box", package.seeall)
local api = require "luci.kwall.api"
local appname = api.appname
local uci = api.uci
local sys = api.sys
local jsonc = api.jsonc
local fs = api.fs
local ok_nixio, _nixio_mod = pcall(require, "nixio")
local nixio = api.nixio or (ok_nixio and _nixio_mod) or nil
local CACHE_PATH = api.CACHE_PATH
local ECH_DNS_TAG = "ech-dns"

local SINGBOX_MIN_VERSION = api.SINGBOX_MIN_VERSION or "1.14.0"
local version_ok, local_version = api.check_singbox_version()
local version_ge_1_15_0 = version_ok and api.compare_versions(local_version, ">=", "1.15.0") or false
local is_sb_extended = api.is_singbox_extended(local_version)
local sb_tags = api.get_singbox_tags() or ""
local has_utls_tag = sb_tags:find("with_utls", 1, true) ~= nil
local has_quic_tag = sb_tags:find("with_quic", 1, true) ~= nil
local has_wireguard_tag = sb_tags:find("with_wireguard", 1, true) ~= nil
local has_masque_tag = sb_tags:find("with_masque", 1, true) ~= nil
local has_sudoku_tag = sb_tags:find("with_sudoku", 1, true) ~= nil
local has_trusttunnel_tag = sb_tags:find("with_trusttunnel", 1, true) ~= nil
local has_mieru_tag = is_sb_extended and (not sb_tags:find("kwall_slim", 1, true) or sb_tags:find("with_mieru", 1, true) ~= nil)
local has_sdns_tag = api.singbox_has_sdns(sb_tags)
local has_ssh_tag = (not sb_tags:find("kwall_slim", 1, true) or sb_tags:find("with_ssh", 1, true) ~= nil)

local NO_RUN = nil
local TMP_PORT = nil

local GLOBAL = {
	DNS_SERVER = {},
	DNS_HOSTNAME = {},
	VPS_EXCLUDE = {},
	PIN_WARNED = {}
}

-- Pure Server-First TCP ports (RFC server greeting precedes any client payload).
-- Exempting only these ports eliminates the 100ms sniff wait on SSH/Git/FTP/SMTP/POP3/IMAP/MySQL/VNC
-- while keeping implicit TLS (465/993/995), HTTP/HTTPS, QUIC, and high-port BitTorrent L7 sniffing 100% intact.
SERVER_FIRST_NO_SNIFF_TCP_PORTS = { 21, 22, 23, 25, 110, 143, 587, 3306, 5900 }

function build_inbound_sniff_rule(inbound_tag, is_udp_only)
	if is_udp_only then
		return {
			action = "sniff",
			inbound = inbound_tag,
			timeout = "100ms",
		}
	end
	return {
		type = "logical",
		mode = "and",
		rules = {
			{ inbound = inbound_tag },
			{ network = { "tcp" }, port = SERVER_FIRST_NO_SNIFF_TCP_PORTS, invert = true },
		},
		action = "sniff",
		timeout = "100ms",
	}
end

local function register_outbound_iface(raw_iface)
	local ifn = api.trim(tostring(raw_iface or ""))
	if ifn == "" or #ifn > 15 or ifn == "." or ifn == ".." or not ifn:match("^[A-Za-z0-9_.:@%-]+$") then
		return nil
	end
	if not NO_RUN then
		fs.mkdirr(api.TMP_IFACE_PATH)
		fs.writefile(api.TMP_IFACE_PATH .. "/" .. ifn, "")
	end
	return ifn
end

local function reset_global_state(no_run)
	NO_RUN = no_run
	TMP_PORT = nil
	GLOBAL = {
		DNS_SERVER = {},
		DNS_HOSTNAME = {},
		VPS_EXCLUDE = {},
		PIN_WARNED = {}
	}
end

local function is_nonzero_xmux_val(v)
	if v == nil or v == "" or v == 0 or v == "0" or v == "0-0" then
		return false
	end
	return true
end

local function build_xmux_object(xm)
	if type(xm) ~= "table" then return nil end
	local out = {}
	local mc = xm.max_concurrency ~= nil and xm.max_concurrency or xm.maxConcurrency
	local mconn = xm.max_connections ~= nil and xm.max_connections or xm.maxConnections
	local creuse = xm.c_max_reuse_times ~= nil and xm.c_max_reuse_times or xm.cMaxReuseTimes
	local hreq = xm.h_max_request_times ~= nil and xm.h_max_request_times or xm.hMaxRequestTimes
	local hreuse = xm.h_max_reusable_secs ~= nil and xm.h_max_reusable_secs or xm.hMaxReusableSecs
	local hka = tonumber(xm.h_keep_alive_period ~= nil and xm.h_keep_alive_period or xm.hKeepAlivePeriod)

	if is_nonzero_xmux_val(mconn) then out.max_connections = mconn end
	if is_nonzero_xmux_val(mc) then out.max_concurrency = mc end
	if out.max_connections ~= nil and out.max_concurrency ~= nil then
		out.max_concurrency = nil
	end
	if is_nonzero_xmux_val(creuse) then out.c_max_reuse_times = creuse end
	if is_nonzero_xmux_val(hreq) then out.h_max_request_times = hreq end
	if is_nonzero_xmux_val(hreuse) then out.h_max_reusable_secs = hreuse end
	if hka and hka > 0 then out.h_keep_alive_period = hka end

	return next(out) ~= nil and out or nil
end

local function apply_xhttp_extra_fields(dst, ex, allow_mode_specific_mode)
	if type(ex) ~= "table" then return end
	if type(ex.headers) == "table" then
		dst.headers = dst.headers or {}
		for hk, hv in pairs(ex.headers) do
			dst.headers[hk] = hv
		end
	end
	local function pick(k_snake, k_camel, k_alt)
		if ex[k_snake] ~= nil then return ex[k_snake] end
		if k_camel and ex[k_camel] ~= nil then return ex[k_camel] end
		if k_alt and ex[k_alt] ~= nil then return ex[k_alt] end
		return nil
	end
	local function pick_bool(k_snake, k_camel)
		local v = pick(k_snake, k_camel)
		if v == nil then return nil end
		if type(v) == "boolean" then return v end
		return tostring(v) == "1" or tostring(v):lower() == "true"
	end

	dst.x_padding_bytes = pick("x_padding_bytes", "xPaddingBytes") or dst.x_padding_bytes
	dst.no_grpc_header = pick_bool("no_grpc_header", "noGRPCHeader")
	dst.no_sse_header = pick_bool("no_sse_header", "noSSEHeader")
	dst.sc_max_each_post_bytes = pick("sc_max_each_post_bytes", "scMaxEachPostBytes")
	dst.sc_min_posts_interval_ms = pick("sc_min_posts_interval_ms", "scMinPostsIntervalMs")
	dst.sc_max_buffered_posts = pick("sc_max_buffered_posts", "scMaxBufferedPosts")
	dst.sc_stream_up_server_secs = pick("sc_stream_up_server_secs", "scStreamUpServerSecs")
	dst.x_padding_obfs_mode = pick_bool("x_padding_obfs_mode", "xPaddingObfsMode")
	dst.x_padding_key = pick("x_padding_key", "xPaddingKey")
	dst.x_padding_header = pick("x_padding_header", "xPaddingHeader")
	dst.x_padding_placement = pick("x_padding_placement", "xPaddingPlacement")
	dst.x_padding_method = pick("x_padding_method", "xPaddingMethod")

	local up_method = pick("uplink_http_method", "uplinkHTTPMethod")
	if type(up_method) == "string" and up_method ~= "" then
		if up_method:upper() == "GET" and allow_mode_specific_mode ~= "packet-up" then
			up_method = "POST"
		end
		dst.uplink_http_method = up_method
	end

	dst.session_placement = pick("session_placement", "sessionPlacement", "sessionIDPlacement")
	dst.session_key = pick("session_key", "sessionKey", "sessionIDKey")
	dst.session_id_table = pick("session_id_table", "sessionIDTable", "sessionTable")
	dst.session_id_length = pick("session_id_length", "sessionIDLength", "sessionLength")
	dst.seq_placement = pick("seq_placement", "seqPlacement")
	dst.seq_key = pick("seq_key", "seqKey")
	local smhb = tonumber(pick("server_max_header_bytes", "serverMaxHeaderBytes"))
	if smhb and smhb > 0 then dst.server_max_header_bytes = math.floor(smhb) end

	local up_place = pick("uplink_data_placement", "uplinkDataPlacement")
	if type(up_place) == "string" and up_place ~= "" then
		if (up_place == "header" or up_place == "cookie") and allow_mode_specific_mode ~= "packet-up" then
			up_place = nil
		end
		dst.uplink_data_placement = up_place
	end
	dst.uplink_data_key = pick("uplink_data_key", "uplinkDataKey")
	dst.uplink_chunk_size = pick("uplink_chunk_size", "uplinkChunkSize")

	local xm = build_xmux_object(ex.xmux or ex.Xmux)
	if xm then dst.xmux = xm end
end

local VALID_UTLS_FINGERPRINTS = {
	["chrome"] = true,
	["firefox"] = true,
	["edge"] = true,
	["safari"] = true,
	["360"] = true,
	["qq"] = true,
	["ios"] = true,
	["android"] = true,
	["random"] = true,
	["randomized"] = true,
}

local EXTENDED_UTLS_FINGERPRINTS = {
	["chrome_psk"] = true,
	["chrome_psk_shuffle"] = true,
	["chrome_padding_psk_shuffle"] = true,
	["chrome_pq"] = true,
	["chrome_pq_psk"] = true,
}

-- Normalize Xray-core uTLS fingerprint IDs (auto, chrome_120, ios_14, golang, none, etc.)
-- so sing-box never fails startup with "unknown uTLS fingerprint".
local function normalize_utls_fingerprint(raw_fp, force_for_reality)
	local fp = api.trim(tostring(raw_fp or "")):lower()
	if fp == "" then
		return force_for_reality and "chrome" or nil
	end
	if fp == "none" or fp == "golang" or fp == "hellogolang" or fp == "go" then
		return force_for_reality and "chrome" or nil
	end
	if VALID_UTLS_FINGERPRINTS[fp] then
		return fp
	end
	if EXTENDED_UTLS_FINGERPRINTS[fp] then
		return is_sb_extended and fp or "chrome"
	end
	if fp == "auto" or fp:find("^chrome") then return "chrome"
	elseif fp:find("^firefox") then return "firefox"
	elseif fp:find("^safari") then return "safari"
	elseif fp:find("^ios") then return "ios"
	elseif fp:find("^edge") then return "edge"
	elseif fp:find("^android") then return "android"
	elseif fp:find("^360") then return "360"
	elseif fp:find("^qq") then return "qq"
	elseif fp:find("^random") then return "randomized"
	end
	return "chrome"
end

local VALID_XHTTP_MODES = {
	["auto"] = true,
	["packet-up"] = true,
	["stream-up"] = true,
	["stream-one"] = true,
}

local VALID_XPADDING_PLACEMENTS = {
	["cookie"] = true,
	["header"] = true,
	["query"] = true,
	["queryInHeader"] = true,
}

local VALID_XPADDING_METHODS = {
	["repeat-x"] = true,
	["tokenish"] = true,
}

local VALID_XHTTP_META_PLACEMENTS = {
	["path"] = true,
	["cookie"] = true,
	["header"] = true,
	["query"] = true,
}

local function normalize_x_padding_bytes(v)
	if type(v) == "number" then
		local n = math.floor(v)
		return (n > 0) and tostring(n) or "100-1000"
	elseif type(v) == "string" then
		local s = api.trim(v)
		local a, b = s:match("^(%-?%d+)%s*%-%s*(%-?%d+)$")
		if a and b then
			local na, nb = tonumber(a), tonumber(b)
			if na and nb and na > 0 and nb >= na then
				return tostring(na) .. "-" .. tostring(nb)
			end
			return "100-1000"
		end
		local single = tonumber(s)
		if single and single > 0 then
			return tostring(math.floor(single))
		end
	end
	return "100-1000"
end

local function sanitize_xhttp_base(dst)
	if type(dst) ~= "table" then return dst end
	-- sing-box-extended checkV2RayXHTTPBaseOptions forbids disabling x_padding_bytes (From <= 0 || To <= 0)
	dst.x_padding_bytes = normalize_x_padding_bytes(dst.x_padding_bytes)
	-- sing-box-extended checkV2RayXHTTPBaseOptions rejects headers containing "host" (case-insensitive)
	if type(dst.headers) == "table" then
		local host_keys = {}
		for hk, hv in pairs(dst.headers) do
			if type(hk) == "string" and hk:lower() == "host" then
				if (not dst.host or dst.host == "") and type(hv) == "string" and api.trim(hv) ~= "" then
					dst.host = api.trim(hv)
				end
				host_keys[#host_keys + 1] = hk
			end
		end
		for _, hk in ipairs(host_keys) do
			dst.headers[hk] = nil
		end
		if next(dst.headers) == nil then
			dst.headers = nil
		end
	end
	if dst.x_padding_placement ~= nil and not VALID_XPADDING_PLACEMENTS[tostring(dst.x_padding_placement)] then
		dst.x_padding_placement = nil
	end
	if dst.x_padding_method ~= nil and not VALID_XPADDING_METHODS[tostring(dst.x_padding_method)] then
		dst.x_padding_method = nil
	end
	if dst.session_placement ~= nil and not VALID_XHTTP_META_PLACEMENTS[tostring(dst.session_placement)] then
		dst.session_placement = nil
	end
	if dst.seq_placement ~= nil and not VALID_XHTTP_META_PLACEMENTS[tostring(dst.seq_placement)] then
		dst.seq_placement = nil
	end
	return dst
end

local function discover_dhcp_lease_files()
	local candidates = {}
	local seen = {}
	local function add_path(p)
		p = api.trim(tostring(p or ""))
		if p ~= "" and not seen[p] and fs.access(p) then
			seen[p] = true
			candidates[#candidates + 1] = p
		end
	end
	local ok_u, cur = pcall(function() return api.uci end)
	if ok_u and cur and cur.foreach then
		pcall(function()
			cur:foreach("dhcp", "dnsmasq", function(s)
				if s and s.leasefile then add_path(s.leasefile) end
			end)
			cur:foreach("dhcp", "odhcpd", function(s)
				if s and s.leasefile then add_path(s.leasefile) end
			end)
		end)
	end
	add_path("/tmp/dhcp.leases")
	add_path("/tmp/hosts/odhcpd")
	add_path("/var/run/odhcpd.leases")
	return (#candidates > 0) and candidates or nil
end

local function build_xhttp_transport(node, base_tls)
	local raw_mode = (node.xhttp_mode and node.xhttp_mode ~= "") and api.trim(node.xhttp_mode) or "auto"
	local mode = VALID_XHTTP_MODES[raw_mode] and raw_mode or "auto"
	local tr = {
		type = "xhttp",
		mode = mode,
		host = (node.xhttp_host and node.xhttp_host ~= "") and node.xhttp_host or nil,
		path = (node.xhttp_path and node.xhttp_path ~= "") and node.xhttp_path or "/",
		x_padding_bytes = "100-1000",
		headers = (node.user_agent and node.user_agent ~= "") and {
			["User-Agent"] = node.user_agent
		} or nil,
	}

	local raw_extra = (node.use_xhttp_extra ~= "0") and node.xhttp_extra or nil
	if type(raw_extra) == "string" and raw_extra ~= "" then
		local decoded = api.base64Decode(raw_extra)
		local ok, parsed = pcall(jsonc.parse, (decoded and decoded ~= "") and decoded or raw_extra)
		if (not ok or type(parsed) ~= "table") and decoded ~= raw_extra then
			ok, parsed = pcall(jsonc.parse, raw_extra)
		end
		if ok and type(parsed) == "table" then
			local ex = parsed.extra or parsed.Extra or parsed
			if type(ex) == "table" then
				apply_xhttp_extra_fields(tr, ex, mode)
				if node.user_agent and node.user_agent ~= "" then
					tr.headers = tr.headers or {}
					if not tr.headers["User-Agent"] and not tr.headers["user-agent"] then
						tr.headers["User-Agent"] = node.user_agent
					end
				end

				local dl = ex.download or ex.downloadSettings or ex.DownloadSettings
				if type(dl) == "table" then
					local d_addr = dl.server or dl.address or dl.Address
					if type(d_addr) == "string" and d_addr ~= "" then
						d_addr = d_addr:gsub("^%[", ""):gsub("%]$", "")
						local xs = dl.xhttpSettings or dl.XhttpSettings or dl.splithttpSettings or dl.SplithttpSettings or dl
						local d_out = {
							server = d_addr,
							server_port = tonumber(dl.server_port or dl.port or dl.Port) or tonumber(node.port),
							host = (type(xs) == "table" and xs.host and xs.host ~= "") and xs.host or tr.host,
							path = (type(xs) == "table" and xs.path and xs.path ~= "") and xs.path or tr.path,
							detour = dl.detour or node.detour,
						}
						if type(xs) == "table" then
							apply_xhttp_extra_fields(d_out, xs.extra or xs.Extra or xs, mode)
						end
						local sec_mode = tostring(dl.security or dl.Security or ""):lower()
						local rs = dl.realitySettings or dl.RealitySettings or dl.reality_settings
						local ts = dl.tlsSettings or dl.TlsSettings or dl.tls_settings
						if type(dl.tls) == "table" then
							d_out.tls = api.clone(dl.tls)
						elseif sec_mode == "reality" or type(rs) == "table" then
							rs = type(rs) == "table" and rs or {}
							local dl_fp = normalize_utls_fingerprint(rs.fingerprint, true) or (base_tls and base_tls.utls and base_tls.utls.fingerprint) or "chrome"
							d_out.tls = {
								enabled = true,
								server_name = rs.serverName or rs.server_name or (base_tls and base_tls.server_name) or d_addr,
								utls = {
									enabled = true,
									fingerprint = dl_fp,
								},
								reality = {
									enabled = true,
									public_key = (rs.publicKey and rs.publicKey ~= "" and rs.publicKey) or (rs.public_key and rs.public_key ~= "" and rs.public_key) or rs.password or (base_tls and base_tls.reality and base_tls.reality.public_key),
									short_id = rs.shortId or rs.short_id or (base_tls and base_tls.reality and base_tls.reality.short_id),
									support_x25519mlkem768 = (is_sb_extended and node.reality_pq ~= "0") and true or nil,
								},
							}
						elseif sec_mode == "tls" or type(ts) == "table" then
							ts = type(ts) == "table" and ts or {}
							local dl_tfp = normalize_utls_fingerprint(ts.fingerprint, false)
							d_out.tls = {
								enabled = true,
								server_name = ts.serverName or ts.server_name or (base_tls and base_tls.server_name) or d_addr,
								insecure = (ts.allowInsecure == true or ts.allow_insecure == true) or (base_tls and base_tls.insecure) or false,
								alpn = (type(ts.alpn) == "table" and #ts.alpn > 0 and ts.alpn) or (base_tls and base_tls.alpn) or nil,
								utls = has_utls_tag and (dl_tfp and { enabled = true, fingerprint = dl_tfp } or (base_tls and base_tls.utls)) or nil,
							}
						elseif sec_mode == "none" then
							d_out.tls = nil
						elseif base_tls then
							d_out.tls = api.clone(base_tls)
						end
						if mode ~= "stream-one" then
							if api.datatypes.hostname(d_addr) and not api.is_ip(d_addr) then
								d_out.domain_resolver = { server = "direct", strategy = node.domain_strategy }
								if node.domain_resolver and (node.domain_resolver_dns or node.domain_resolver_dns_https) then
									GLOBAL.VPS_EXCLUDE[d_addr:lower()] = true
								end
							end
							sanitize_xhttp_base(d_out)
							tr.download = d_out
							node.download_address = d_addr
						end
					end
				end
			end
		end
	end
	if mode == "stream-one" then
		tr.download = nil
	end
	sanitize_xhttp_base(tr)
	return tr
end

local function assert_singbox_version(no_run)
	if version_ok then
		return true
	end
	local disp = (local_version and local_version ~= "") and local_version or "unknown"
	local msg = string.format("错误：当前 Sing-Box 版本 (%s) 低于最低支持基线 %s+，已拒绝生成配置并终止启动！请升级 Sing-Box 核心。", disp, SINGBOX_MIN_VERSION)
	if not no_run then
		api.log(msg)
	end
	io.stderr:write(msg .. "\n")
	return false
end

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
	local ok_su, simple_util = pcall(require, "luci.kwall.util_simple_shunt")
	if ok_su and simple_util and simple_util.COMMON_NTP_DOMAINS then
		for _, v in ipairs(simple_util.COMMON_NTP_DOMAINS) do
			if not seen[v] then seen[v] = true; list[#list + 1] = v end
		end
	end
	return list
end

local KNOWN_DOH_IPS = api.KNOWN_PUBLIC_DNS_ANYCAST_IPS

local function get_log_level(s)
	if s == "warning" then s = "warn" end
	return s
end

local function get_adaptive_mem_profile()
	local meminfo = fs.readfile("/proc/meminfo")
	local mem_kb = meminfo and tonumber(meminfo:match("MemTotal:%s*(%d+)")) or nil
	if not mem_kb or mem_kb <= 0 then
		return nil, nil, nil, nil, "128 MB"
	end
	if mem_kb <= 262144 then
		return 2048, "64 MB", 2048, 128, "56 MB"
	elseif mem_kb <= 524288 then
		return 4096, "112 MB", 4096, 256, "96 MB"
	end
	local high_oom_mb = math.min(512, math.max(160, math.floor((mem_kb / 1024) * 0.35)))
	return nil, nil, nil, nil, tostring(high_oom_mb) .. " MB"
end

local function format_quic_window(val)
	if val == nil then return nil end
	local s = api.trim(tostring(val))
	if s == "" then return nil end
	if s:match("^%d+$") then
		local n = tonumber(s)
		if not n or n <= 0 then return nil end
		if n >= 65536 then
			if n % 1048576 == 0 then
				return tostring(math.floor(n / 1048576)) .. " MB"
			end
			return tostring(math.max(1, math.floor(n / 1024))) .. " KB"
		end
		return tostring(n) .. " MB"
	end
	local num, unit = s:match("^(%d+)%s*([kKmMgG]?[bB])$")
	if num and unit then
		return num .. " " .. unit:upper()
	end
	return nil
end

local function consolidate_multitag_rulesets(rs_list)
	if type(rs_list) ~= "table" or #rs_list < 2 then
		return rs_list
	end
	local groups = {}
	local group_order = {}
	local passthrough = {}
	for _, rs in ipairs(rs_list) do
		local matched = false
		if rs.type == "remote" and type(rs.tag) == "string" and not rs.initial_path and type(rs.url) == "string" then
			local ext = rs.url:match("%.(srs)$") or rs.url:match("%.(json)$")
			if ext then
				local suffix = "/" .. rs.tag .. "." .. ext
				if #rs.url > #suffix and rs.url:sub(-#suffix) == suffix then
					local prefix = rs.url:sub(1, #rs.url - #suffix)
					local tpl_url = prefix .. "/{tag}." .. ext
					local gkey = table.concat({
						tostring(rs.format or ""),
						tpl_url,
						tostring(rs.http_client or ""),
						tostring(rs.update_interval or "")
					}, "|")
					local g = groups[gkey]
					if not g then
						g = {
							format = rs.format,
							tpl_url = tpl_url,
							http_client = rs.http_client,
							update_interval = rs.update_interval,
							items = {}
						}
						groups[gkey] = g
						group_order[#group_order + 1] = g
					end
					g.items[#g.items + 1] = rs
					matched = true
				end
			end
		end
		if not matched then
			passthrough[#passthrough + 1] = rs
		end
	end
	local out = {}
	for _, g in ipairs(group_order) do
		if #g.items >= 2 then
			local tags = {}
			for _, item in ipairs(g.items) do
				tags[#tags + 1] = item.tag
			end
			table.sort(tags)
			out[#out + 1] = {
				type = "remote",
				tag = tags,
				format = g.format,
				url = g.tpl_url,
				http_client = g.http_client,
				update_interval = g.update_interval,
			}
		else
			out[#out + 1] = g.items[1]
		end
	end
	for _, rs in ipairs(passthrough) do
		out[#out + 1] = rs
	end
	return out
end

local VALID_SPOOF_METHODS = {
	["wrong-sequence"] = true,
	["wrong-checksum"] = true,
	["wrong-ack"] = true,
	["wrong-md5"] = true,
	["wrong-timestamp"] = true,
}

function parse_tls_spoof_spec(raw)
	local s = api.trim(tostring(raw or ""))
	if s == "" then return nil, nil end
	local dom, method = s:match("^([^#]+)#(.+)$")
	if dom then
		dom = api.trim(dom)
		method = api.trim(method):lower()
		if not VALID_SPOOF_METHODS[method] then
			return nil, nil
		end
	else
		dom = s
		method = nil
	end
	if not api.datatypes.hostname(dom) or api.is_ip(dom) then
		return nil, nil
	end
	return dom, method
end

local function parse_uint32_or_range(val)
	local s = api.trim(tostring(val or ""))
	if s == "" then return nil end
	if s:match("^%d+$") then return tonumber(s) end
	local a, b = s:match("^(%d+)[%-:](%d+)$")
	if a and b then return a .. "-" .. b end
	return nil
end

local function build_wireguard_amnezia(node)
	if not is_sb_extended or type(node) ~= "table" or node.wireguard_amnezia ~= "1" then
		return nil
	end
	local amz = {
		jc = tonumber(node.amnezia_jc),
		jmin = tonumber(node.amnezia_jmin),
		jmax = tonumber(node.amnezia_jmax),
		s1 = tonumber(node.amnezia_s1),
		s2 = tonumber(node.amnezia_s2),
		s3 = tonumber(node.amnezia_s3),
		s4 = tonumber(node.amnezia_s4),
		h1 = parse_uint32_or_range(node.amnezia_h1),
		h2 = parse_uint32_or_range(node.amnezia_h2),
		h3 = parse_uint32_or_range(node.amnezia_h3),
		h4 = parse_uint32_or_range(node.amnezia_h4),
	}
	for idx = 1, 5 do
		local iv = api.trim(tostring(node["amnezia_i" .. idx] or ""))
		if iv ~= "" then amz["i" .. idx] = iv end
	end
	return next(amz) and amz or nil
end

local function build_warp_amnezia(node)
	if not is_sb_extended or type(node) ~= "table" or node.warp_amnezia ~= "1" then
		return nil
	end
	local amz = {
		jc = tonumber(node.amnezia_jc),
		jmin = tonumber(node.amnezia_jmin),
		jmax = tonumber(node.amnezia_jmax),
	}
	for idx = 1, 5 do
		local iv = api.trim(tostring(node["amnezia_i" .. idx] or ""))
		if iv ~= "" then amz["i" .. idx] = iv end
	end
	return next(amz) and amz or nil
end

local function build_cf_profile(node, prefix, detour_tag)
	local p = {}
	local function getf(k)
		local v = api.trim(tostring(node[prefix .. "_" .. k] or ""))
		return (v ~= "") and v or nil
	end
	p.id = getf("id")
	p.auth_token = getf("auth_token")
	p.private_key = getf("private_key")
	p.license_key = getf("license")
	if node[prefix .. "_recreate"] == "1" then p.recreate = true end
	if detour_tag and detour_tag ~= "" and detour_tag ~= "direct" then
		p.detour = detour_tag
	end
	return next(p) and p or nil
end

local function build_masque_extended_tls(node, fragment_flag, record_fragment_flag, fragment_fallback_delay)
	local t = {}
	local sni = api.trim(tostring(node.tls_serverName or ""))
	if sni ~= "" then t.server_name = sni end
	if node.tls_allowInsecure == "1" then t.insecure = true end
	if node.cipherSuites and api.trim(node.cipherSuites) ~= "" then
		local cs = api.split(node.cipherSuites, ":")
		if cs and #cs > 0 then t.cipher_suites = cs end
	end
	if fragment_flag == true or fragment_flag == "segment" then
		t.fragment = fragment_flag
		if fragment_fallback_delay and fragment_fallback_delay ~= "" then
			t.fragment_fallback_delay = fragment_fallback_delay
		end
	elseif fragment_flag == "record" then
		t.fragment = "record"
	end
	if record_fragment_flag == true then t.record_fragment = true end
	return next(t) and t or nil
end

local DEFAULT_REALM_STUN_SERVERS = {
	"stun.sip.us:3478",
	"stun.nextcloud.com:3478",
	"global.stun.twilio.com:3478",
}

local function normalize_realm_stun_servers(primary, fallback)
	local src = primary
	if not src or (type(src) == "table" and #src == 0) or (type(src) == "string" and api.trim(src) == "") then
		src = fallback
	end
	local out = {}
	if type(src) == "table" then
		for _, item in ipairs(src) do
			for tok in tostring(item or ""):gmatch("[^,%s]+") do
				tok = api.trim(tok)
				if tok ~= "" then out[#out + 1] = tok end
			end
		end
	elseif type(src) == "string" then
		for tok in src:gmatch("[^,%s]+") do
			tok = api.trim(tok)
			if tok ~= "" then out[#out + 1] = tok end
		end
	end
	if #out == 0 then
		return api.clone(DEFAULT_REALM_STUN_SERVERS)
	end
	return out
end

local function normalize_wg_prefixes(raw)
	if not raw then return nil end
	local items = (type(raw) == "table") and raw or { raw }
	local out = {}
	for _, entry in ipairs(items) do
		for tok in tostring(entry or ""):gmatch("[^,%s]+") do
			tok = api.trim(tok):gsub("^%[", ""):gsub("%]$", "")
			if tok ~= "" then
				if tok:find("/", 1, true) then
					out[#out + 1] = tok
				elseif api.datatypes.ip4addr(tok) then
					out[#out + 1] = tok .. "/32"
				elseif api.datatypes.ip6addr(tok) then
					out[#out + 1] = tok .. "/128"
				else
					out[#out + 1] = tok
				end
			end
		end
	end
	return (#out > 0) and out or nil
end

local function parse_mieru_port_ranges(raw)
	local out = {}
	for item in tostring(raw or ""):gmatch("[^,%s]+") do
		item = api.trim(item):gsub(":", "-")
		local a, b = item:match("^(%d+)%-(%d+)$")
		if a and b then
			local na, nb = tonumber(a), tonumber(b)
			if na and nb and na >= 1 and nb <= 65535 and na <= nb then
				out[#out + 1] = tostring(na) .. "-" .. tostring(nb)
			end
		elseif item:match("^%d+$") then
			local n = tonumber(item)
			if n and n >= 1 and n <= 65535 then
				out[#out + 1] = tostring(n) .. "-" .. tostring(n)
			end
		end
	end
	return (#out > 0) and out or nil
end

local function normalize_bandwidth_speed(val)
	local s = api.trim(tostring(val or ""))
	if s == "" or s == "0" then return nil end
	if s:match("^%d+$") then
		return s .. " mbps"
	end
	local num, unit = s:match("^(%d+%.?%d*)%s*([%a/]+)$")
	if num and unit then
		local ul = unit:lower():gsub("/s$", "ps")
		return num .. " " .. ul
	end
	return nil
end

local function sanitize_cache_db_flag(raw_flag, no_run_mode)
	local f = tostring(raw_flag or "global"):gsub("[^%w_%-]", "_")
	if f == "" then f = "global" end
	if no_run_mode then
		f = "preview_" .. f
	end
	return f
end

local function build_proxy_tls_opts(singbox_settings)
	singbox_settings = singbox_settings or {}
	local spoof = api.trim(singbox_settings.tls_spoof or "")
	local fb_delay = api.normalize_fragment_fallback_delay and api.normalize_fragment_fallback_delay(singbox_settings.fragment_fallback_delay) or nil
	if fb_delay == "" then fb_delay = nil end
	return {
		fragment = singbox_settings.fragment == "1" or nil,
		record_fragment = singbox_settings.record_fragment == "1" or nil,
		fragment_fallback_delay = (singbox_settings.fragment == "1" and fb_delay) or nil,
		tls_spoof = (spoof ~= "") and spoof or nil,
	}
end

function extract_endpoints(outbounds_tbl, endpoints_tbl)
	endpoints_tbl = endpoints_tbl or {}
	if not outbounds_tbl then
		return endpoints_tbl
	end
	local _, _, _, wg_pool_buffers = get_adaptive_mem_profile()
	for i = #outbounds_tbl, 1, -1 do
		local value = outbounds_tbl[i]
		if value.type == "wireguard" then
			-- https://sing-box.sagernet.org/migration/#migrate-wireguard-outbound-to-endpoint
			endpoints_tbl[#endpoints_tbl + 1] = {
				type = "wireguard",
				tag = value.tag,
				system = value.system_interface,
				name = value.interface_name,
				mtu = value.mtu,
				address = normalize_wg_prefixes(value.local_address),
				private_key = value.private_key,
				preallocated_buffers_per_pool = (is_sb_extended and not NO_RUN) and wg_pool_buffers or nil,
				amnezia = is_sb_extended and value.amnezia or nil,
				peers = {
					{
						address = value.server,
						port = value.server_port,
						public_key = value.peer_public_key,
						pre_shared_key = value.pre_shared_key,
						allowed_ips = {"0.0.0.0/0", "::/0"},
						persistent_keepalive_interval = value.persistent_keepalive_interval,
						reserved = (not is_sb_extended) and value.reserved or nil,
					}
				},
				domain_resolver = value.domain_resolver,
				bind_interface = value.bind_interface,
				routing_mark = value.routing_mark,
				detour = value.detour
			}
			table.remove(outbounds_tbl, i)
		elseif value.type == "warp" then
			local prof = value.profile
			if value.detour and value.detour ~= "" and value.detour ~= "direct" then
				prof = prof or {}
				if not prof.detour then prof.detour = value.detour end
			end
			endpoints_tbl[#endpoints_tbl + 1] = {
				type = "warp",
				tag = value.tag,
				address = value.address,
				port = value.port,
				mtu = value.mtu,
				persistent_keepalive_interval = value.persistent_keepalive_interval,
				preallocated_buffers_per_pool = (is_sb_extended and not NO_RUN) and wg_pool_buffers or nil,
				amnezia = value.amnezia,
				profile = prof,
				domain_resolver = value.domain_resolver,
				bind_interface = value.bind_interface,
				routing_mark = value.routing_mark,
				detour = value.detour,
			}
			table.remove(outbounds_tbl, i)
		elseif value.type == "masque-client" then
			endpoints_tbl[#endpoints_tbl + 1] = value
			table.remove(outbounds_tbl, i)
		end
	end
	return endpoints_tbl
end

function add_ech_dns(dns, outbounds, direct_detour)
	local domains, seen = {}, {}
	for _, outbound in ipairs(outbounds) do
		local tls = outbound.tls
		local ech = tls and tls.ech
		if ech and ech.enabled and not ech.config then
			local query_name = ech.query_server_name or tls.server_name
			if not query_name or query_name == "" then
				query_name = outbound.server and api.datatypes.hostname(outbound.server) and outbound.server
			end
			if query_name then
				if not seen[query_name] then
					domains[#domains + 1] = query_name
					seen[query_name] = true
				end
				-- sing-box can query ECH through the outbound resolver, bypassing DNS rules.
				if not outbound.domain_resolver then
					outbound.domain_resolver = {}
				end
				outbound.domain_resolver.server = ECH_DNS_TAG
			end
		end
	end
	if #domains > 0 then
		table.insert(dns.servers, {
			tag = ECH_DNS_TAG,
			type = "https",
			server = api.is_returnhome_mode() and "1.1.1.1" or "223.5.5.5",
			detour = direct_detour
		})
		dns.rules = dns.rules or {}
		table.insert(dns.rules, 1, {
			action = "route",
			domain = domains,
			server = ECH_DNS_TAG
		})
	end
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

		local proxy_tag, fragment, record_fragment, fragment_fallback_delay, tls_spoof, raw_tag
		if proxy_table ~= nil and type(proxy_table) == "table" then
			raw_tag = proxy_table.raw_tag
			proxy_tag = proxy_table.tag or nil
			-- Sing-Box 1.12+/1.14+/1.15+ forbids tls.fragment / record_fragment / fragment_fallback_delay
			-- on QUIC outbounds (hysteria, hysteria2, tuic, quic transport, trusttunnel_quic) and upstream ignores/rejects on REALITY.
			local is_quic_proto = (node.protocol == "hysteria" or node.protocol == "hysteria2" or node.protocol == "tuic"
				or node.transport == "quic" or (node.protocol == "trusttunnel" and node.trusttunnel_quic == "1")
				or (node.protocol == "masque" and tostring(node.masque_network or "h3") ~= "h2"))
			local allow_frag = (not is_quic_proto and node.reality ~= "1" and node.protocol ~= "naive"
				and (node.protocol ~= "masque" or is_sb_extended) and node.hysteria2_realms ~= "1")
			if allow_frag then
				local norm_fb = api.normalize_fragment_fallback_delay and api.normalize_fragment_fallback_delay(proxy_table.fragment_fallback_delay) or nil
				if norm_fb == "" then norm_fb = nil end
				if version_ge_1_15_0 then
					if proxy_table.fragment then
						fragment = "segment"
						fragment_fallback_delay = norm_fb
					elseif proxy_table.record_fragment then
						fragment = "record"
					end
				else
					fragment = proxy_table.fragment and true or nil
					record_fragment = proxy_table.record_fragment and true or nil
					if fragment then
						fragment_fallback_delay = norm_fb
					end
				end
			end
			tls_spoof = proxy_table.tls_spoof or nil
		end

		if node.type ~= "sing-box" then
			if node.type == "Socks" then
				node.protocol = "socks"
				proxy_tag = "socks <- " .. node_id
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
						local config_file = string.format("nodesocks_%s_%s.json", node_id, new_port)
						if tag and node_id and not tag:find(node_id) then
							config_file = string.format("nodesocks_%s_%s_%s.json", tag, node_id, new_port)
						end
						sys.call(string.format("/usr/share/kwall/app.sh run_socks %s %s bind=127.0.0.1 %s %s %s >/dev/null",
							api.util.shellquote("flag=" .. tostring(new_port)),
							api.util.shellquote("node=" .. tostring(node_id)),
							api.util.shellquote("socks_port=" .. tostring(new_port)),
							api.util.shellquote("config_file=" .. tostring(config_file)),
							api.util.shellquote("relay_port=" .. tostring(relay_port))
						))
						if relay_port == "" then
							api.set_socks_port_to_cache(node_id, new_port)
						end
					end
				end
				if new_port then
					node = {
						protocol = "socks",
						address = "127.0.0.1",
						port = new_port
					}
					proxy_tag = "socks <- " .. node_id
				end
			end
		else
			if proxy_tag then
				node.detour = proxy_tag
			end
		end

		if remarks and not raw_tag then
			tag = tag .. ":" .. remarks
		end

		local ov_addr = api.trim(tostring(node.override_address or "")):gsub("^%[", ""):gsub("%]$", "")
		local ov_port = tonumber(node.override_port)
		if ov_addr ~= "" and node.type == "sing-box" then
			local orig_host = api.trim(tostring(node.address or ""))
			if orig_host ~= "" and not api.is_ip(orig_host) then
				if (node.tls == "1" or node.reality == "1") and api.trim(tostring(node.tls_serverName or "")) == "" then
					node.tls_serverName = orig_host
				end
				if node.transport == "ws" and api.trim(tostring(node.ws_host or "")) == "" then
					node.ws_host = orig_host
				elseif node.transport == "httpupgrade" and api.trim(tostring(node.httpupgrade_host or "")) == "" then
					node.httpupgrade_host = orig_host
				elseif node.transport == "http" and api.trim(tostring(node.http_host or "")) == "" then
					node.http_host = orig_host
				elseif node.transport == "xhttp" and api.trim(tostring(node.xhttp_host or "")) == "" then
					node.xhttp_host = orig_host
				end
			end
			node.address = ov_addr
			if ov_port and ov_port >= 1 and ov_port <= 65535 then
				node.port = tostring(ov_port)
			end
		end

		node.address = (node.address or ""):lower()

		result = {
			_id = node_id,
			_flag = flag,
			_flag_proxy_tag = proxy_tag,
			tag = tag,
			type = node.protocol,
			server = node.address,
			server_port = tonumber(node.port),
			domain_resolver = {
				server = "direct",
				strategy = node.domain_strategy
			},
			detour = node.detour,
			tcp_fast_open = (node.tcp_fast_open == "1" or node.tcp_fast_open == "true") and true or nil,
		}

		if api.datatypes.hostname(node.address) and node.domain_resolver and (node.domain_resolver_dns or node.domain_resolver_dns_https) then
			local dns_proto = node.domain_resolver
			local server_address
			local server_port
			local server_path
			if dns_proto == "https" then
				local _a = api.parseDoH(node.domain_resolver_dns_https)
				if _a then
					server_address = _a.hostname
					server_port = _a.port or 443
					server_path = _a.pathname or ""
					if _a.hostname and api.datatypes.hostname(_a.hostname) then
						GLOBAL.DNS_HOSTNAME[_a.hostname] = true
					end
				end
			else
				server_address = api.trim(tostring(node.domain_resolver_dns or ""))
				server_port = 53
				local b6, p6 = server_address:match("^%[([^%]]+)%]:(%d+)$")
				if b6 then
					server_address = b6
					server_port = tonumber(p6) or 53
				elseif server_address:find("^%[.*%]$") then
					server_address = server_address:sub(2, -2)
				elseif not api.datatypes.ip6addr(server_address) then
					local h4, p4 = server_address:match("^([^:]+):(%d+)$")
					if h4 then
						server_address = h4
						server_port = tonumber(p4) or 53
					end
				end
			end
			local dns_key = dns_proto .. "|" .. tostring(server_address) .. "|" .. tostring(server_port) .. "|" .. tostring(server_path or "")
			if not GLOBAL.DNS_SERVER[dns_key] then
				GLOBAL.DNS_SERVER[dns_key] = {
					server = {
						tag = "dns-node-" .. api.gen_random_char(),
						type = dns_proto,
						server = server_address,
						server_port = server_port,
						path = server_path,
						domain_resolver = "direct",
						detour = "direct"
					},
					domain = {}
				}
			end
			local exists
			for _, d in ipairs(GLOBAL.DNS_SERVER[dns_key].domain) do
				if d == node.address then exists = true; break end
			end
			if not exists then table.insert(GLOBAL.DNS_SERVER[dns_key].domain, node.address) end
			result.domain_resolver.server = GLOBAL.DNS_SERVER[dns_key].server.tag
			GLOBAL.VPS_EXCLUDE[node.address] = true
		end

		local tls = nil
		if node.protocol == "masque" then
			node.alpn = nil
			node.utls = nil
			node.reality = nil
			node.transport = nil
			node.mux = nil
		end
		if node.protocol == "hysteria" or node.protocol == "hysteria2" or node.protocol == "tuic" or node.protocol == "naive" or node.protocol == "masque" or node.transport == "quic" then
			node.tls = "1"
		end
		if node.tls == "1" or node.protocol == "trusttunnel" or (node.protocol == "sudoku" and node.tls == "1") then
			local alpn = nil
			if node.alpn and node.alpn ~= "default" then
				alpn = {}
				string.gsub(node.alpn, '[^' .. "," .. ']+', function(w)
					table.insert(alpn, w)
				end)
			end
			tls = {
				enabled = true,
				disable_sni = (node.tls_disable_sni == "1") and true or false, --不要在 ClientHello 中发送服务器名称.
				server_name = node.tls_serverName, --用于验证返回证书上的主机名，除非设置不安全。它还包含在 ClientHello 中以支持虚拟主机，除非它是 IP 地址。
				insecure = node.tls_allowInsecure == "1", --接受任何服务器证书。
				alpn = alpn, --支持的应用层协议协商列表，按优先顺序排列。如果两个对等点都支持 ALPN，则选择的协议将是此列表中的一个，如果没有相互支持的协议则连接将失败。
				--min_version = "1.2",
				--max_version = "1.3",
				fragment = fragment,
				fragment_fallback_delay = fragment_fallback_delay,
				record_fragment = record_fragment,
				certificate = (node.tls_certificate == "1" and node.tls_certificate_pem ~= "") and api.split(node.tls_certificate_pem:gsub("\\n", "\n"), "\n") or nil,
				cipher_suites = (node.cipherSuites and node.cipherSuites ~= "") and api.split(node.cipherSuites, ":") or nil,
				ech = (node.ech == "1") and (function()
					local function get_ech_domain(s) --兼容 "域名+DNS" 格式 ECH
						local domain, dns = s:match("^([^+]+)%+(.+)$")
						if not domain or not dns then return nil end
						if not (dns:match("^https?://") or dns:match("^tcp://") or dns:match("^udp://") or dns:match("^h2c://")) then
							return nil
						end
						if not domain:match("^[%w%-%.]+%.[%a]+$") then return nil end
						return domain
					end
					local ech = { enabled = true }
					local config = api.trim(node.ech_config)
					local qname = api.trim(node.ech_query_server_name)
					if config ~= "" and qname == "" then
						qname = get_ech_domain(config) or ""
						if qname == "" and not (config:match("%-+%s*BEGIN") and config:match("%-+%s*END")) then
							config = "-----BEGIN ECH CONFIGS-----\n" .. config:gsub("%s+", "") .. "\n-----END ECH CONFIGS-----"
						end
					end
					if qname ~= "" then
						ech.query_server_name = qname
					elseif config ~= "" then
						ech.config = api.split(config:gsub("\\n", "\n"), "\n")
					end
					return ech
				end)() or nil,
				utls = (function()
					if node.reality == "1" then
						return {
							enabled = true,
							fingerprint = normalize_utls_fingerprint(node.fingerprint, true) or "chrome",
						}
					elseif node.utls == "1" and has_utls_tag then
						local nfp = normalize_utls_fingerprint(node.fingerprint or "chrome", false)
						if nfp then
							return { enabled = true, fingerprint = nfp }
						end
					end
					return nil
				end)(),
				reality = (node.reality == "1") and {
					enabled = true,
					public_key = node.reality_publicKey,
					short_id = node.reality_shortId,
					support_x25519mlkem768 = (is_sb_extended and node.reality_pq ~= "0") and true or nil,
				} or nil
			}
			if tls_spoof and tls_spoof ~= "" then
				local spoof_dom, spoof_method = parse_tls_spoof_spec(tls_spoof)
				if spoof_dom then
					local is_tcp_tls = (node.protocol ~= "hysteria" and node.protocol ~= "hysteria2" and node.protocol ~= "tuic" and node.protocol ~= "naive" and node.protocol ~= "masque" and node.transport ~= "quic" and not (node.protocol == "trusttunnel" and node.trusttunnel_quic == "1"))
					local is_direct_dial = (not proxy_tag and not node.detour and node.chain_proxy ~= "1")
					local eff_sni = (node.tls_serverName and node.tls_serverName ~= "") and node.tls_serverName or node.address
					if is_tcp_tls and is_direct_dial and node.reality ~= "1" and node.tls_disable_sni ~= "1"
						and eff_sni and not api.is_ip(eff_sni) and api.datatypes.hostname(eff_sni)
						and eff_sni:lower() ~= spoof_dom:lower() then
						tls.spoof = spoof_dom
						if is_sb_extended and spoof_method then
							tls.spoof_method = spoof_method
						end
					end
				end
			end
			if node.protocol ~= "naive" and node.tls_pubkeySHA256 and node.tls_pubkeySHA256 ~= "" then
				local pks = {}
				for token in node.tls_pubkeySHA256:gmatch("[^,%s]+") do
					pks[#pks + 1] = api.sha256_to_base64(token)
				end
				if #pks > 0 then
					tls.certificate_public_key_sha256 = pks
				end
			end
			if node.tls_pinSHA256 and node.tls_pinSHA256 ~= "" then
				if version_ge_1_15_0 then
					local certs = {}
					for token in node.tls_pinSHA256:gmatch("[^,%s]+") do
						certs[#certs + 1] = api.sha256_to_base64(token)
					end
					if #certs > 0 then
						tls.certificate_sha256 = certs
					end
				elseif not NO_RUN and not GLOBAL.PIN_WARNED._session_logged then
					GLOBAL.PIN_WARNED._session_logged = true
					local warn_flag = (api.TMP_PATH or "/tmp/etc/kwall") .. "/.pin_sha256_warned"
					if not fs.access(warn_flag) then
						pcall(fs.mkdirr, api.TMP_PATH or "/tmp/etc/kwall")
						pcall(fs.writefile, warn_flag, "1")
						api.log(string.format("  * 提示：节点【%s】等配置了证书链 SHA256 指纹 (tls_pinSHA256)，当前 Sing-Box %s 暂不支持 certificate_sha256（需 1.15.0+）已自动忽略该字段；1.14.x 下如需指纹锁定请改用公钥指纹 (spki / tls_pubkeySHA256)。", remarks or node_id or tag, local_version or "1.14"))
					end
				end
			end
		end

		local mux = nil
		local is_xtls_flow = (node.protocol == "vless" and tostring(node.flow or ""):lower():find("^xtls") ~= nil)
		if node.mux == "1" and node.transport ~= "xhttp" and not is_xtls_flow then
			local mux_proto = node.mux_type or "h2mux"
			if mux_proto == "rmux" and not is_sb_extended then
				mux_proto = "h2mux"
			end
			mux = {
				enabled = true,
				protocol = mux_proto,
				max_connections = ( (node.tcpbrutal == "1") and 1 ) or tonumber(node.mux_concurrency) or 4,
				padding = (node.mux_padding == "1") and true or false,
				--min_streams = 4,
				--max_streams = 0,
				brutal = {
					enabled = (node.tcpbrutal == "1") and true or false,
					up_mbps = tonumber(node.tcpbrutal_up_mbps) or 10,
					down_mbps = tonumber(node.tcpbrutal_down_mbps) or 50,
				},
			}
		end

		local v2ray_transport = nil

		if node.transport == "tcp" and node.tcp_guise == "http" then
			local path = node.tcp_guise_http_path
			if type(path) == "table" then path = path[1] end
			local h_val = node.tcp_guise_http_host
			if type(h_val) == "table" and #h_val == 0 then h_val = nil
			elseif h_val == "" then h_val = nil end
			v2ray_transport = {
				type = "http",
				host = h_val,
				path = (path and path ~= "") and path or "/",
				headers = node.user_agent and {
					["User-Agent"] = node.user_agent
				} or nil,
			}
			--不强制执行 TLS。如果未配置 TLS，将使用纯 HTTP 1.1。
		end

		if node.transport == "http" then
			v2ray_transport = {
				type = "http",
				host = node.http_host or {},
				path = node.http_path or "/",
				headers = node.user_agent and {
					["User-Agent"] = node.user_agent
				} or nil,
				idle_timeout = (node.http_h2_health_check == "1") and api.format_go_time(node.http_h2_read_idle_timeout, "15s") or nil,
				ping_timeout = (node.http_h2_health_check == "1") and api.format_go_time(node.http_h2_health_check_timeout, "15s") or nil,
			}
			--不强制执行 TLS。如果未配置 TLS，将使用纯 HTTP 1.1。
		end

		if node.transport == "ws" then
			v2ray_transport = {
				type = "ws",
				path = node.ws_path or "/",
				headers = (node.ws_host or node.user_agent) and {
					Host = node.ws_host,
					["User-Agent"] = node.user_agent
				} or nil,
			}
			local path, query = (node.ws_path or "/"):match("^(.-)%?(.*)$")
			local params, query_params = {}, {}
			for v in (query or ""):gmatch("[^&]+") do
				local eq = v:find("=", 1, true)
				local rk = api.UrlDecode(eq and v:sub(1, eq - 1) or v)
				local rv = eq and api.UrlDecode(v:sub(eq + 1)) or nil
				if rk and rk ~= "" then
					params[rk] = rv
					if rk ~= "ed" and rk ~= "eh" then
						table.insert(query_params, v)
					end
				end
			end
			local ed = tonumber(params.ed)
			if ed then
				-- Consume early-data options while preserving the remaining query.
				v2ray_transport.path = path
				if #query_params > 0 then
					v2ray_transport.path = path .. "?" .. table.concat(query_params, "&")
				end
				v2ray_transport.max_early_data = ed
				v2ray_transport.early_data_header_name = params.eh or "Sec-WebSocket-Protocol"
			elseif params.eh and params.eh ~= "" then
				v2ray_transport.early_data_header_name = params.eh
			end
		end

		if node.transport == "httpupgrade" then
			v2ray_transport = {
				type = "httpupgrade",
				host = node.httpupgrade_host,
				path = node.httpupgrade_path or "/",
				headers = node.user_agent and {
					["User-Agent"] = node.user_agent
				} or nil
			}
		end

		if node.transport == "quic" then
			if not has_quic_tag then
				return nil
			end
			v2ray_transport = {
				type = "quic"
			}
			-- QUIC 传输层已内置 TLS 加密
		end

		if node.transport == "grpc" then
			v2ray_transport = {
				type = "grpc",
				service_name = node.grpc_serviceName,
				idle_timeout = (node.grpc_health_check == "1") and api.format_go_time(node.grpc_idle_timeout, "15s") or nil,
				ping_timeout = (node.grpc_health_check == "1") and api.format_go_time(node.grpc_health_check_timeout, "15s") or nil,
				permit_without_stream = (node.grpc_permit_without_stream == "1") and true or nil,
			}
		end

		if node.transport == "xhttp" then
			if not is_sb_extended then return nil end
			v2ray_transport = build_xhttp_transport(node, tls)
		end

		if node.transport == "mkcp" then
			if not is_sb_extended then return nil end
			local hdr_type = (node.mkcp_guise and node.mkcp_guise ~= "" and node.mkcp_guise ~= "none" and node.mkcp_guise ~= "dns") and node.mkcp_guise or nil
			v2ray_transport = {
				type = "mkcp",
				mtu = tonumber(node.mkcp_mtu) or 1350,
				tti = tonumber(node.mkcp_tti) or 50,
				uplink_capacity = tonumber(node.mkcp_uplinkCapacity) or 12,
				downlink_capacity = tonumber(node.mkcp_downlinkCapacity) or 100,
				congestion = (node.mkcp_congestion == "1") and true or false,
				read_buffer_size = tonumber(node.mkcp_readBufferSize) or 2,
				write_buffer_size = tonumber(node.mkcp_writeBufferSize) or 2,
				header_type = hdr_type,
				seed = (node.mkcp_seed and node.mkcp_seed ~= "") and node.mkcp_seed or nil,
			}
		end

		local protocol_table = nil

		if node.protocol == "socks" then
			protocol_table = {
				version = "5",
				username = (node.username and node.password) and node.username or nil,
				password = (node.username and node.password) and node.password or nil,
				udp_over_tcp = node.uot == "1" and {
					enabled = true,
					version = 2
				} or nil,
			}
		end

		if node.protocol == "http" then
			protocol_table = {
				username = (node.username and node.password) and node.username or nil,
				password = (node.username and node.password) and node.password or nil,
				path = nil,
				headers = nil,
				tls = tls
			}
		end

		if node.protocol == "shadowsocks" then
			local ss_plugin = (node.plugin_enabled == "1" and node.plugin) or nil
			local ss_plugin_opts = (node.plugin_enabled == "1" and node.plugin_opts) or nil
			-- Translate Xray Shadowsocks + streamSettings (ws / quic / tcp+http) into Sing-Box built-in SIP003 plugins
			if not ss_plugin and node.shadowtls ~= "1" then
				if node.transport == "ws" then
					ss_plugin = "v2ray-plugin"
					local popts = { "mode=websocket", "mux=0" }
					local whost = (node.tls == "1" and node.tls_serverName and node.tls_serverName ~= "") and node.tls_serverName or node.ws_host or node.address
					if whost and whost ~= "" then popts[#popts + 1] = "host=" .. tostring(whost) end
					local wpath = (node.ws_path and node.ws_path ~= "") and node.ws_path or "/"
					popts[#popts + 1] = "path=" .. tostring(wpath)
					if node.tls == "1" then popts[#popts + 1] = "tls" end
					ss_plugin_opts = table.concat(popts, ";")
				elseif node.transport == "quic" then
					ss_plugin = "v2ray-plugin"
					local qopts = { "mode=quic" }
					local qhost = (node.tls_serverName and node.tls_serverName ~= "") and node.tls_serverName or node.address
					if qhost and qhost ~= "" then qopts[#qopts + 1] = "host=" .. tostring(qhost) end
					ss_plugin_opts = table.concat(qopts, ";")
				elseif (node.transport == "tcp" or node.transport == "raw") and node.tcp_guise == "http" then
					ss_plugin = "obfs-local"
					local ohost = type(node.tcp_guise_http_host) == "table" and node.tcp_guise_http_host[1] or node.tcp_guise_http_host or node.address
					ss_plugin_opts = "obfs=http" .. ((ohost and ohost ~= "") and (";obfs-host=" .. tostring(ohost)) or "")
				end
			end
			protocol_table = {
				method = node.method or nil,
				password = node.password or "",
				plugin = ss_plugin,
				plugin_opts = ss_plugin_opts,
				udp_over_tcp = (not ss_plugin and node.uot == "1") and {
					enabled = true,
					version = 2
				} or nil,
				multiplex = (not ss_plugin) and mux or nil,
			}
		end

		if node.protocol == "trojan" then
			protocol_table = {
				password = node.password,
				tls = tls,
				multiplex = mux,
				transport = v2ray_transport
			}
		end

		if node.protocol == "vmess" then
			protocol_table = {
				uuid = node.uuid,
				security = node.security,
				alter_id = (node.alter_id) and tonumber(node.alter_id) or 0,
				global_padding = (node.global_padding == "1") and true or false,
				authenticated_length = (node.authenticated_length == "1") and true or false,
				tls = tls,
				packet_encoding = "xudp", -- 与原生 Xray 默认 XUDP (Cone NAT) 保持完全一致
				multiplex = mux,
				transport = v2ray_transport,
			}
		end

		if node.protocol == "vless" then
			local raw_enc = (node.encryption and node.encryption ~= "" and node.encryption ~= "none") and api.trim(node.encryption) or nil
			local vless_enc = is_sb_extended and raw_enc or nil
			if raw_enc and not is_sb_extended and not NO_RUN then
				api.log(string.format("  * 提示：节点【%s】启用了 Xray VLESS Encryption，需安装 sing-box-extended 核心方可生效。", remarks or node_id or tag))
			end
			local norm_flow = (node.flow == "xtls-rprx-vision-udp443") and "xtls-rprx-vision" or node.flow
			if norm_flow ~= "xtls-rprx-vision" then norm_flow = nil end
			local is_raw_tcp = (not node.transport or node.transport == "" or node.transport == "tcp" or node.transport == "raw") and node.tcp_guise ~= "http"
			local allow_flow = (is_raw_tcp and node.mux ~= "1" and (node.tls == "1" or vless_enc ~= nil))
			protocol_table = {
				uuid = node.uuid,
				encryption = vless_enc,
				flow = (allow_flow and norm_flow) or nil,
				tls = tls,
				packet_encoding = "xudp",
				multiplex = mux,
				transport = v2ray_transport,
			}
		end

		if node.protocol == "wireguard" and has_wireguard_tag then
			local wg_reserved = nil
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
			protocol_table = {
				system_interface = nil,
				interface_name = nil,
				local_address = node.wireguard_local_address,
				private_key = node.wireguard_secret_key,
				peer_public_key = node.wireguard_public_key,
				pre_shared_key = node.wireguard_preSharedKey,
				reserved = wg_reserved,
				mtu = (function()
					local m = tonumber(node.wireguard_mtu)
					if proxy_tag and proxy_tag ~= '' and (not m or m > 1320) then return 1280 end
					return m
				end)(),
				persistent_keepalive_interval = tonumber(node.wireguard_keepAlive),
				amnezia = build_wireguard_amnezia(node),
			}
		end

		if node.protocol == "hysteria" and has_quic_tag then
			local server_ports = {}
			if node.hysteria_hop then
				node.hysteria_hop = string.gsub(node.hysteria_hop, "-", ":")
				for range in node.hysteria_hop:gmatch("([^,]+)") do
					range = api.trim(range)
					if range:match("^%d+$") then
						table.insert(server_ports, range .. ":" .. range)
					elseif range:match("^%d+:%d+$") then
						table.insert(server_ports, range)
					end
				end
				if #server_ports > 0 then
					result.server_port = nil
				end
			end
			protocol_table = {
				server_ports = next(server_ports) and server_ports or nil,
				hop_interval = (function()
							if not next(server_ports) then return nil end
							local v = tonumber((node.hysteria_hop_interval or "30"):match("^%d+"))
							return (v and v >= 5) and (v .. "s") or "30s"
						end)(),
				up_mbps = tonumber(node.hysteria_up_mbps),
				down_mbps = tonumber(node.hysteria_down_mbps),
				obfs = node.hysteria_obfs,
				auth = (node.hysteria_auth_type == "base64") and node.hysteria_auth_password or nil,
				auth_str = (node.hysteria_auth_type == "string") and node.hysteria_auth_password or nil,
				stream_receive_window = format_quic_window(node.hysteria_recv_window_conn),
				connection_receive_window = format_quic_window(node.hysteria_recv_window),
				disable_path_mtu_discovery = (node.hysteria_disable_mtu_discovery == "1") and true or false,
				tls = tls
			}
		end

		if node.protocol == "shadowtls" then
			local st_ver = tostring(node.shadowtls_version or "")
			protocol_table = {
				version = tonumber(st_ver),
				password = (st_ver == "2" or st_ver == "3") and node.password or nil,
				tls = tls,
			}
		end

		if node.protocol == "tuic" and has_quic_tag then
			protocol_table = {
				uuid = node.uuid,
				password = node.password,
				congestion_control = node.tuic_congestion_control or "cubic",
				udp_relay_mode = node.tuic_udp_relay_mode or "native",
				udp_over_stream = false,
				zero_rtt_handshake = (node.tuic_zero_rtt_handshake == "1") and true or false,
				heartbeat = (tonumber(node.tuic_heartbeat) or 3) .. "s",
				tls = tls
			}
			node.tuic_alpn = (node.tuic_alpn and node.tuic_alpn ~= "default") and node.tuic_alpn or "h3"
			local alpn = {}
			string.gsub(node.tuic_alpn, '[^,]+', function(w)
				table.insert(alpn, w)
			end)
			if #alpn > 0 then protocol_table.tls.alpn = alpn end
		end

		if node.protocol == "hysteria2" and has_quic_tag then
			local server_ports = {}
			if node.hysteria2_hop and node.hysteria2_realms ~= "1" then
				node.hysteria2_hop = string.gsub(node.hysteria2_hop, "-", ":")
				for range in node.hysteria2_hop:gmatch("([^,]+)") do
					range = api.trim(range)
					if range:match("^%d+$") then
						table.insert(server_ports, range .. ":" .. range)
					elseif range:match("^%d+:%d+$") then
						table.insert(server_ports, range)
					end
				end
				if #server_ports > 0 then
					result.server_port = nil
				end
			end
			local interval, interval_max
			if next(server_ports) then
				interval = "30s"
				local t = node.hysteria2_hop_interval or "30s"
				if t:find("-", 1, true) then
					local min, max = t:match("^(%d+)%-(%d+)$")
					min = tonumber(min)
					max = tonumber(max)
					if min and max then
						min = (min >= 5) and min or 5
						max = (max >= min) and max or min
						interval = min .. "s"
						interval_max = max .. "s"
					end
				else
					t = tonumber(t:match("^%d+"))
					t = (t and t >= 5) and t or 30
					interval = t .. "s"
				end
			end
			protocol_table = {
				server_ports = next(server_ports) and server_ports or nil,
				hop_interval = interval,
				hop_interval_max = interval_max,
				up_mbps = (node.hysteria2_up_mbps and tonumber(node.hysteria2_up_mbps)) and tonumber(node.hysteria2_up_mbps) or nil,
				down_mbps = (node.hysteria2_down_mbps and tonumber(node.hysteria2_down_mbps)) and tonumber(node.hysteria2_down_mbps) or nil,
				obfs = (function(t)
					local pw = api.trim(tostring(node.hysteria2_obfs_password or ""))
					if not t or t == "" or pw == "" then return nil end
					local o = {
						type = t,
						password = pw
					}
					if t == "gecko" then
						local min = tonumber(node.hysteria2_obfs_MinPacketSize) or 512
						local max = tonumber(node.hysteria2_obfs_MaxPacketSize) or 1200
						if min <= 0 or min > max or max > 2048 then
							min = 512
							max = 1200
						end
						o.min_packet_size = min
						o.max_packet_size = max
					end
					return o
				end)(node.hysteria2_obfs_type),
				password = node.hysteria2_auth_password or nil,
				idle_timeout = (function(t)
					t = tonumber(tostring(t or "30"):match("^%d+"))
					return (t and t >= 4 and t <= 120) and t .. "s" or "30s"
				end)(node.hysteria2_idle_timeout),
				keep_alive_period = (function(t)
					t = tonumber(tostring(t or "0"):match("^%d+"))
					return (t and t >= 2 and t <= 60) and t .. "s" or nil
				end)(node.hysteria2_keep_alive_period),
				stream_receive_window = format_quic_window(node.hysteria2_stream_recv_win),
				connection_receive_window = format_quic_window(node.hysteria2_conn_recv_win),
				disable_path_mtu_discovery = (node.hysteria2_disable_mtu_discovery == "1") or nil,
				bbr_profile = (node.hysteria2_bbr_profile and node.hysteria2_bbr_profile ~= "") and node.hysteria2_bbr_profile or nil,
				disable_chrome_parrot = (node.hysteria2_disable_chrome_parrot == "1") and true or nil,
				tls = tls,
				realm = (node.hysteria2_realms == "1") and (function()
					local realm = api.parse_realm_uri(node.hysteria2_realm_url)
					if realm then
						result.server = nil
						result.server_port = nil
						realm.server_url = (realm.scheme == "realm+http" and "http://" or "https://") .. realm.server_url
						realm.stun_servers = normalize_realm_stun_servers(realm.stun_servers, node.hysteria2_realm_stun)
						realm.scheme = nil
						realm.address = nil
						realm.port = nil
						realm.port_mapping = (node.hysteria2_realm_upnp == "1") and { enabled = true } or nil
						realm.http_client = "direct_http_client"
						return realm
					end
					return nil
				end)() or nil
			}
		end

		if node.protocol == "anytls" then
			local custom_meta = api.trim(node.anytls_client_metadata or "")
			protocol_table = {
				password = (node.password and node.password ~= "") and node.password or "",
				idle_session_check_interval = "30s",
				idle_session_timeout = "30s",
				min_idle_session = 5,
				client_metadata = (custom_meta ~= "") and custom_meta or nil,
				tls = tls
			}
		end

		if node.protocol == "ssh" and has_ssh_tag then
			protocol_table = {
				user = (node.username and node.username ~= "") and node.username or "root",
				password = (node.password and node.password ~= "") and node.password or "",
				private_key = node.ssh_priv_key,
				private_key_passphrase = node.ssh_priv_key_pp,
				host_key = node.ssh_host_key,
				host_key_algorithms = node.ssh_host_key_algo,
				client_version = node.ssh_client_version
			}
		end

		if node.protocol == "naive" and sb_tags:find("with_naive_outbound", 1, true) ~= nil then
			protocol_table = {
				username = (node.username and node.username ~= "") and node.username or "",
				password = (node.password and node.password ~= "") and node.password or "",
				insecure_concurrency = tonumber(node.naive_insecure_concurrency or 0) > 0 and tonumber(node.naive_insecure_concurrency) or 0,
				udp_over_tcp = node.uot == "1" and {
					enabled = true,
					version = 2
				} or false,
				extra_headers = node.user_agent and {
					["User-Agent"] = node.user_agent
				} or nil,
				quic = node.naive_quic == "1" and true or false,
				quic_congestion_control = (node.naive_quic == "1" and node.naive_congestion_control) and node.naive_congestion_control or nil,
				tls = tls
			}
		end

		if node.protocol == "warp" and is_sb_extended and has_wireguard_tag then
			local w_addr = api.trim(tostring(node.address or ""))
			local w_port = tonumber(node.port)
			result.server = nil
			result.server_port = nil
			result.tcp_fast_open = nil
			if w_addr == "" or api.is_ip(w_addr) then
				result.domain_resolver = nil
			end
			protocol_table = {
				type = "warp",
				address = (w_addr ~= "") and w_addr or nil,
				port = (w_port and w_port > 0) and w_port or nil,
				mtu = (function()
					local m = tonumber(node.wireguard_mtu)
					if proxy_tag and proxy_tag ~= "" and (not m or m > 1320) then return 1280 end
					return m
				end)(),
				persistent_keepalive_interval = (tonumber(node.wireguard_keepAlive) and tonumber(node.wireguard_keepAlive) > 0) and tonumber(node.wireguard_keepAlive) or nil,
				amnezia = build_warp_amnezia(node),
				profile = build_cf_profile(node, "warp", proxy_tag),
			}
		end

		if node.protocol == "masque" then
			if is_sb_extended then
				if not has_masque_tag then
					return nil
				end
				local m_addr = api.trim(tostring(node.address or ""))
				local m_ip = (m_addr ~= "" and api.is_ip(m_addr)) and m_addr:gsub("^%[", ""):gsub("%]$", "") or nil
				local m_port = tonumber(node.port)
				local m_net = tostring(node.masque_network or "h3")
				result.server = nil
				result.server_port = nil
				result.domain_resolver = nil
				result.tcp_fast_open = nil
				protocol_table = {
					type = "masque",
					address = m_ip,
					port = (m_ip ~= nil and m_port and m_port > 0) and m_port or nil,
					use_http2 = (m_net == "h2") and true or nil,
					use_l4_proxy = (m_net == "h3-l4proxy") and true or nil,
					use_ipv6 = (node.masque_ipv6 == "1") and true or nil,
					congestion_controller = (node.masque_congestion and node.masque_congestion ~= "") and node.masque_congestion or nil,
					profile = build_cf_profile(node, "masque", proxy_tag),
					tls = build_masque_extended_tls(node, fragment, record_fragment, fragment_fallback_delay),
				}
			elseif version_ge_1_15_0 and has_quic_tag then
				local headers = {}
				if node.user_agent and node.user_agent ~= "" then
					headers["user-agent"] = { node.user_agent }
				end
				for line in (node.masque_headers or ""):gsub("\\n", "\n"):gmatch("[^\r\n]+") do
					local key, value = line:match("^%s*([^:]+):%s*(.-)%s*$")
					if key then headers[api.trim(key):lower()] = { value } end
				end
				protocol_table = {
					type = "masque-client",
					username = not headers.authorization and node.username or nil,
					password = not headers.authorization and node.password or nil,
					path = (node.masque_path and node.masque_path ~= "") and node.masque_path or nil,
					headers = next(headers) and headers or nil,
					tls = tls
				}
			else
				return nil
			end
		end

		if node.protocol == "mieru" and has_mieru_tag then
			local m_ranges = parse_mieru_port_ranges(node.mieru_port_range)
			if m_ranges and (not result.server_port or result.server_port == 0) then
				result.server_port = nil
			end
			local m_tr = tostring(node.mieru_transport or "TCP"):upper()
			if m_tr ~= "UDP" then m_tr = "TCP" end
			if m_tr == "UDP" then result.tcp_fast_open = nil end
			protocol_table = {
				server_ports = m_ranges,
				transport = m_tr,
				username = (node.username and node.username ~= "") and node.username or nil,
				password = (node.password and node.password ~= "") and node.password or nil,
				multiplexing = (node.mieru_multiplexing and node.mieru_multiplexing ~= "") and node.mieru_multiplexing or nil,
				handshake_mode = (node.mieru_handshake_mode and node.mieru_handshake_mode ~= "") and node.mieru_handshake_mode or nil,
				traffic_pattern = (node.mieru_traffic_pattern and node.mieru_traffic_pattern ~= "") and node.mieru_traffic_pattern or nil,
				mtu = (tonumber(node.mieru_mtu) and tonumber(node.mieru_mtu) > 0) and tonumber(node.mieru_mtu) or nil,
			}
		end

		if node.protocol == "sudoku" and is_sb_extended and has_sudoku_tag then
			local hm_on = (node.sudoku_http_mask == "1")
			local pmin = tonumber(node.sudoku_padding_min)
			local pmax = tonumber(node.sudoku_padding_max)
			protocol_table = {
				key = tostring(node.sudoku_key or node.password or ""),
				aead_method = (node.sudoku_aead and node.sudoku_aead ~= "") and node.sudoku_aead or nil,
				table_type = (node.sudoku_table_type and node.sudoku_table_type ~= "") and node.sudoku_table_type or nil,
				padding_min = pmin,
				padding_max = pmax,
				custom_table = (node.sudoku_custom_table and node.sudoku_custom_table ~= "") and node.sudoku_custom_table or nil,
				multiplex = (node.sudoku_multiplex and node.sudoku_multiplex ~= "") and node.sudoku_multiplex or nil,
				http_mask = hm_on and {
					enabled = true,
					mode = (node.sudoku_http_mask_mode and node.sudoku_http_mask_mode ~= "") and node.sudoku_http_mask_mode or nil,
					host = (node.sudoku_http_mask_host and node.sudoku_http_mask_host ~= "") and node.sudoku_http_mask_host or nil,
					path_root = (node.sudoku_path_root and node.sudoku_path_root ~= "") and node.sudoku_path_root or nil,
					multiplex = (node.sudoku_http_mask_mux and node.sudoku_http_mask_mux ~= "") and node.sudoku_http_mask_mux or nil,
					tls = (node.tls == "1") and tls or nil,
				} or nil,
			}
		end

		if node.protocol == "trusttunnel" and is_sb_extended and has_trusttunnel_tag then
			local tt_quic = (node.trusttunnel_quic == "1") and has_quic_tag
			if tt_quic then result.tcp_fast_open = nil end
			protocol_table = {
				username = (node.username and node.username ~= "") and node.username or nil,
				password = (node.password and node.password ~= "") and node.password or nil,
				quic = tt_quic or nil,
				congestion_controller = (tt_quic and node.trusttunnel_congestion and node.trusttunnel_congestion ~= "") and node.trusttunnel_congestion or nil,
				health_check = (node.trusttunnel_health_check == "1") and true or nil,
				tls = tls,
			}
		end

		if node.protocol == "snell" and is_sb_extended then
			local snell_ver = (tonumber(node.snell_version) == 6) and 6 or 4
			protocol_table = {
				version = snell_ver,
				psk = tostring(node.snell_psk or ""),
				userkey = (node.password and node.password ~= "") and node.password or nil,
				reuse = node.snell_reuse == "1" and true or false,
				network = (node.snell_network and node.snell_network ~= "") and node.snell_network or nil,
				obfs_mode = (snell_ver == 4 and node.snell_obfs_mode and node.snell_obfs_mode ~= "") and node.snell_obfs_mode or nil,
				obfs_host = (snell_ver == 4 and node.snell_obfs_host and node.snell_obfs_host ~= "") and node.snell_obfs_host or nil,
				mode = (snell_ver == 6 and node.snell_mode and node.snell_mode ~= "") and node.snell_mode or nil,
			}
		end

		if node.protocol == "custom_json" then
			local eff_iface = (tostring(node.chain_proxy or "") == "3") and node.outbound_iface or ""
			local custom_ob, eps = api.parse_custom_outbound_json(node.custom_outbound_json, tag, node.detour or "", eff_iface)
			if not custom_ob then
				return nil
			end
			custom_ob._id = node_id
			custom_ob._flag = flag
			custom_ob._flag_proxy_tag = proxy_tag
			custom_ob.tag = tag
			if node.detour and node.detour ~= "" and (not custom_ob.detour or custom_ob.detour == "") then
				custom_ob.detour = node.detour
			end
			if eff_iface ~= "" and (not custom_ob.bind_interface or custom_ob.bind_interface == "") then
				custom_ob.detour = nil
				custom_ob.bind_interface = eff_iface
			end
			if type(custom_ob.server) == "string" and api.datatypes.hostname(custom_ob.server) and custom_ob.domain_resolver == nil then
				custom_ob.domain_resolver = { server = "direct", strategy = node.domain_strategy }
			end
			for _, ep in ipairs(eps or {}) do
				if ep.server and api.datatypes.hostname(ep.server) then
					GLOBAL.DNS_HOSTNAME[ep.server:lower()] = true
				end
			end
			return custom_ob
		end

		if not protocol_table then
			return nil
		end
		for key, value in pairs(protocol_table) do
			result[key] = value
		end
	end
	return result
end

local _CHAIN_VISITED_STACK = {}
local _CHAIN_DEPTH = 0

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
	if not assert_singbox_version(true) then
		return nil
	end
	reset_global_state(true)
	local endpoints = {}
	local inbounds = {}
	local outbounds = {
		{ type = "direct", tag = "direct" }
	}

	if node.protocol == "masque" then
		node.tls = "1"
		node.reality = nil
	elseif node.protocol == "hysteria" or node.protocol == "hysteria2" or node.protocol == "tuic" or node.protocol == "naive" or node.protocol == "anytls" or node.protocol == "trusttunnel" or node.transport == "quic" then
		node.tls = "1"
	end

	local tls = {
		enabled = true,
		certificate_path = (node.tls_use_pem ~= "1") and node.tls_certificateFile or nil,
		key_path = (node.tls_use_pem ~= "1") and node.tls_keyFile or nil,
		certificate = (node.tls_use_pem == "1" and node.tls_certificate) and api.split(node.tls_certificate:gsub("\\n", "\n"), "\n") or nil,
		key = (node.tls_use_pem == "1" and node.tls_key) and api.split(node.tls_key:gsub("\\n", "\n"), "\n") or nil,
		alpn = (node.alpn and node.alpn ~= "default") and (function()
			local alpn = {}
			string.gsub(node.alpn, '[^,]+', function(w)
				table.insert(alpn, w)
			end)
			if #alpn > 0 then return alpn end
			return nil
		end)() or nil
	}

	if node.tls == "1" and node.reality == "1" then
		tls.certificate_path = nil
		tls.key_path = nil
		tls.certificate = nil
		tls.key = nil
		tls.server_name = node.reality_handshake_server
		tls.reality = {
			enabled = true,
			private_key = node.reality_private_key,
			short_id = type(node.reality_shortId) == "table" and node.reality_shortId or {
				node.reality_shortId or ""
			},
			handshake = {
				server = node.reality_handshake_server,
				server_port = tonumber(node.reality_handshake_server_port) or 443
			}
		}
	end

	if node.tls == "1" and node.ech == "1" then
		tls.ech = {
			enabled = true,
			key = node.ech_key and api.split(node.ech_key:gsub("\\n", "\n"), "\n") or nil
		}
	end

	local mux = nil
	if node.mux == "1" then
		mux = {
			enabled = true,
			padding = (node.mux_padding == "1") and true or false,
			brutal = {
				enabled = (node.tcpbrutal == "1") and true or false,
				up_mbps = tonumber(node.tcpbrutal_up_mbps) or 10,
				down_mbps = tonumber(node.tcpbrutal_down_mbps) or 50,
			},
		}
	end

	local v2ray_transport = nil

	if node.transport == "http" then
		v2ray_transport = {
			type = "http",
			host = node.http_host or {},
			path = node.http_path or "/",
		}
	end

	if node.transport == "ws" then
		v2ray_transport = {
			type = "ws",
			path = node.ws_path or "/",
			headers = (node.ws_host ~= nil) and { Host = node.ws_host } or nil,
			early_data_header_name = (node.ws_earlyDataHeaderName) and node.ws_earlyDataHeaderName or "Sec-WebSocket-Protocol"
		}
	end

	if node.transport == "httpupgrade" then
		v2ray_transport = {
			type = "httpupgrade",
			host = node.httpupgrade_host,
			path = node.httpupgrade_path or "/",
		}
	end

	if node.transport == "quic" then
		v2ray_transport = {
			type = "quic"
		}
		-- QUIC 传输层已内置 TLS 加密
	end

	if node.transport == "grpc" then
		v2ray_transport = {
			type = "grpc",
			service_name = node.grpc_serviceName,
		}
	end

	if node.transport == "xhttp" and is_sb_extended then
		local srv_mode_raw = (node.xhttp_mode and node.xhttp_mode ~= "") and api.trim(node.xhttp_mode) or "auto"
		local srv_mode = VALID_XHTTP_MODES[srv_mode_raw] and srv_mode_raw or "auto"
		v2ray_transport = sanitize_xhttp_base({
			type = "xhttp",
			mode = srv_mode,
			host = (node.xhttp_host and node.xhttp_host ~= "") and node.xhttp_host or nil,
			path = (node.xhttp_path and node.xhttp_path ~= "") and node.xhttp_path or "/",
			x_padding_bytes = "100-1000",
			sc_max_each_post_bytes = tonumber(node.xhttp_maxuploadsize) or nil,
			sc_max_buffered_posts = tonumber(node.xhttp_maxconcurrentuploads) or nil,
		})
	end

	if node.transport == "mkcp" and is_sb_extended then
		local hdr_type = (node.mkcp_guise and node.mkcp_guise ~= "" and node.mkcp_guise ~= "none" and node.mkcp_guise ~= "dns") and node.mkcp_guise or nil
		v2ray_transport = {
			type = "mkcp",
			mtu = tonumber(node.mkcp_mtu) or 1350,
			tti = tonumber(node.mkcp_tti) or 50,
			uplink_capacity = tonumber(node.mkcp_uplinkCapacity) or 12,
			downlink_capacity = tonumber(node.mkcp_downlinkCapacity) or 100,
			congestion = (node.mkcp_congestion == "1") and true or false,
			read_buffer_size = tonumber(node.mkcp_readBufferSize) or 2,
			write_buffer_size = tonumber(node.mkcp_writeBufferSize) or 2,
			header_type = hdr_type,
			seed = (node.mkcp_seed and node.mkcp_seed ~= "") and node.mkcp_seed or nil,
		}
	end

	local inbound = {
		type = node.protocol,
		tag = "inbound",
		listen = "::",
		listen_port = tonumber(node.port),
	}

	local users = nil
	if node.users and #node.users > 0 then
		users = {}
		for i, v in ipairs(node.users) do
			local user = api.uci_get_s(v) or {}
			if user[".type"] == "user" then
				local u = {}
				if node.protocol == "mixed" or node.protocol == "socks" or node.protocol == "http" or node.protocol == "naive" or node.protocol == "masque" then
					u.username = user.username
					u.password = user.password
				end
				if node.protocol == "shadowsocks" or node.protocol == "trojan" or node.protocol == "hysteria2" or node.protocol == "anytls" or node.protocol == "mieru" or node.protocol == "trusttunnel" then
					u.name = user.username
					u.password = user.password
				end
				if node.protocol == "vmess" then
					u.name = user.username
					u.uuid = user.uuid
					u.alterId = 0
				end
				if node.protocol == "vless" then
					local is_raw_tcp = (not node.transport or node.transport == "" or node.transport == "tcp" or node.transport == "raw")
					u.name = user.username
					u.uuid = user.uuid
					u.flow = (is_raw_tcp and node.flow and node.flow ~= "") and node.flow or nil
				end
				if node.protocol == "hysteria" then
					u.name = user.username
					u.auth_str = user.password
				end
				if node.protocol == "tuic" then
					u.name = user.username
					u.password = user.password
					u.uuid = user.uuid
				end
				if node.protocol == "wireguard" then
					u.public_key = user.wireguard_public_key
					u.pre_shared_key = user.wireguard_pre_shared_key
					u.allowed_ips = normalize_wg_prefixes(user.allowed_ips) or {}
					u.persistent_keepalive_interval = 0
				end
				if node.protocol == "snell" then
					u.name = user.username
					u.userkey = user.password
				end
				users[#users + 1] = u
			end
		end
		if #users == 0 then
			users = nil
		end
	end

	local protocol_table = nil

	if node.protocol == "masque" and (not is_sb_extended) and version_ge_1_15_0 and has_quic_tag then
		tls.alpn = nil
		protocol_table = {
			type = "masque-server",
			users = users,
			path = (node.masque_path and node.masque_path ~= "") and node.masque_path or nil,
			address = node.masque_address,
			mtu = tonumber(node.masque_mtu or 1280),
			tls = tls
		}
	end

	if node.protocol == "mixed" then
		protocol_table = {
			users = users,
			set_system_proxy = false
		}
	end

	if node.protocol == "socks" then
		protocol_table = {
			users = users
		}
	end

	if node.protocol == "http" then
		protocol_table = {
			users = users,
			tls = (node.tls == "1") and tls or nil,
		}
	end

	if node.protocol == "shadowsocks" then
		protocol_table = {
			method = node.method,
			password = node.ss_password,
			users = users,
			multiplex = mux,
		}
	end

	if node.protocol == "vmess" then
		if users then
			protocol_table = {
				users = users,
				tls = (node.tls == "1") and tls or nil,
				multiplex = mux,
				transport = v2ray_transport,
			}
		end
	end

	if node.protocol == "vless" then
		if users then
			protocol_table = {
				users = users,
				decryption = (node.decryption and node.decryption ~= "" and node.decryption ~= "none") and node.decryption or nil,
				tls = (node.tls == "1") and tls or nil,
				multiplex = (node.transport ~= "xhttp") and mux or nil,
				transport = v2ray_transport,
			}
		end
	end

	if node.protocol == "trojan" then
		if users then
			protocol_table = {
				users = users,
				tls = (node.tls == "1") and tls or nil,
				fallback = nil,
				fallback_for_alpn = nil,
				multiplex = mux,
				transport = v2ray_transport,
			}
		end
	end

	if node.protocol == "naive" and has_quic_tag then
		if users then
			protocol_table = {
				users = users,
				tls = tls
			}
		end
	end

	if node.protocol == "hysteria" and has_quic_tag then
		protocol_table = {
			up_mbps = tonumber(node.hysteria_up_mbps),
			down_mbps = tonumber(node.hysteria_down_mbps),
			obfs = node.hysteria_obfs,
			users = users,
			stream_receive_window = format_quic_window(node.hysteria_recv_window_conn),
			connection_receive_window = format_quic_window(node.hysteria_recv_window_client),
			max_concurrent_streams = node.hysteria_max_conn_client and tonumber(node.hysteria_max_conn_client) or nil,
			disable_path_mtu_discovery = (node.hysteria_disable_mtu_discovery == "1") and true or false,
			tls = tls
		}
	end

	if node.protocol == "tuic" and has_quic_tag then
		tls.alpn = (node.tuic_alpn and node.tuic_alpn ~= "default") and (function()
			local alpn = {}
			string.gsub(node.tuic_alpn, '[^,]+', function(w)
				table.insert(alpn, w)
			end)
			if #alpn > 0 then return alpn end
			return nil
		end)() or nil
		protocol_table = {
			users = users,
			congestion_control = node.tuic_congestion_control or "cubic",
			zero_rtt_handshake = (node.tuic_zero_rtt_handshake == "1") and true or false,
			heartbeat = (tonumber(node.tuic_heartbeat) or 3) .. "s",
			tls = tls
		}
	end

	if node.protocol == "hysteria2" and has_quic_tag then
		protocol_table = {
			up_mbps = (node.hysteria2_ignore_client_bandwidth ~= "1" and node.hysteria2_up_mbps and tonumber(node.hysteria2_up_mbps)) and tonumber(node.hysteria2_up_mbps) or nil,
			down_mbps = (node.hysteria2_ignore_client_bandwidth ~= "1" and node.hysteria2_down_mbps and tonumber(node.hysteria2_down_mbps)) and tonumber(node.hysteria2_down_mbps) or nil,
			obfs = (function(t)
				local pw = api.trim(tostring(node.hysteria2_obfs_password or ""))
				if not t or t == "" or pw == "" then return nil end
				local o = {
					type = t,
					password = pw
				}
				if t == "gecko" then
					local min = tonumber(node.hysteria2_obfs_MinPacketSize) or 512
					local max = tonumber(node.hysteria2_obfs_MaxPacketSize) or 1200
					if min <= 0 or min > max or max > 2048 then
						min = 512
						max = 1200
					end
					o.min_packet_size = min
					o.max_packet_size = max
				end
				return o
			end)(node.hysteria2_obfs_type),
			users = users,
			ignore_client_bandwidth = (node.hysteria2_ignore_client_bandwidth == "1") and true or false,
			bbr_profile = (node.hysteria2_bbr_profile and node.hysteria2_bbr_profile ~= "") and node.hysteria2_bbr_profile or nil,
			tls = tls,
			realm = (node.hysteria2_realms == "1") and (function()
				local realm = api.parse_realm_uri(node.hysteria2_realm_url)
				if realm then
					realm.server_url = (realm.scheme == "realm+http" and "http://" or "https://") .. realm.server_url
					realm.stun_servers = normalize_realm_stun_servers(realm.stun_servers, node.hysteria2_realm_stun)
					realm.scheme = nil
					realm.address = nil
					realm.port = nil
					realm.stun_domain_resolver = "direct"
					realm.port_mapping = (node.hysteria2_realm_upnp == "1") and { enabled = true } or nil
					realm.http_client = "direct_http_client"
					return realm
				end
				return nil
			end)() or nil
		}
	end

	if node.protocol == "anytls" then
		if users then
			protocol_table = {
				users = users,
				tls = tls,
			}
		end
	end

	if node.protocol == "wireguard" and has_wireguard_tag then
		inbound.listen = nil
		inbound.system = node.wireguard_system_interface == "1" and true or false
		inbound.name = "sbwg_" .. node[".name"]
		inbound.mtu = tonumber(node.wireguard_mtu or 1408)
		inbound.address = normalize_wg_prefixes(node.wireguard_local_address)
		inbound.private_key = node.wireguard_private_key
		inbound.amnezia = build_wireguard_amnezia(node)
		if users then
			if is_sb_extended then
				for _, pr in ipairs(users) do pr.reserved = nil end
			end
			inbound.peers = users
		end
	end

	if node.protocol == "mieru" and has_mieru_tag then
		local m_ranges = parse_mieru_port_ranges(node.mieru_port_range)
		if m_ranges and (not inbound.listen_port or inbound.listen_port == 0) then
			inbound.listen_port = nil
		end
		local m_tr = tostring(node.mieru_transport or "TCP"):upper()
		if m_tr ~= "UDP" then m_tr = "TCP" end
		protocol_table = {
			listen_ports = m_ranges,
			transport = m_tr,
			users = users,
			traffic_pattern = (node.mieru_traffic_pattern and node.mieru_traffic_pattern ~= "") and node.mieru_traffic_pattern or nil,
			mtu = (tonumber(node.mieru_mtu) and tonumber(node.mieru_mtu) > 0) and tonumber(node.mieru_mtu) or nil,
		}
	end

	if node.protocol == "sudoku" and is_sb_extended and has_sudoku_tag then
		protocol_table = {
			key = tostring(node.sudoku_key or ""),
			aead_method = (node.sudoku_aead and node.sudoku_aead ~= "") and node.sudoku_aead or nil,
			table_type = (node.sudoku_table_type and node.sudoku_table_type ~= "") and node.sudoku_table_type or nil,
			disable_http_mask = (node.sudoku_http_mask == "0") and true or nil,
			http_mask_mode = (node.sudoku_http_mask_mode and node.sudoku_http_mask_mode ~= "") and node.sudoku_http_mask_mode or nil,
			path_root = (node.sudoku_path_root and node.sudoku_path_root ~= "") and node.sudoku_path_root or nil,
			fallback = (node.sudoku_fallback and node.sudoku_fallback ~= "") and node.sudoku_fallback or nil,
		}
	end

	if node.protocol == "trusttunnel" and is_sb_extended and has_trusttunnel_tag then
		protocol_table = {
			users = users,
			network = (node.trusttunnel_quic == "1" and has_quic_tag) and { "tcp", "udp" } or { "tcp" },
			congestion_controller = (node.trusttunnel_congestion and node.trusttunnel_congestion ~= "") and node.trusttunnel_congestion or nil,
			tls = tls,
		}
	end

	if node.protocol == "snell" and is_sb_extended then
		local snell_ver = (tonumber(node.snell_version) == 6) and 6 or 5
		protocol_table = {
			users = users,
			version = snell_ver,
			psk = tostring(node.snell_psk or ""),
			obfs_mode = (snell_ver == 5 and node.snell_obfs_mode and node.snell_obfs_mode ~= "") and node.snell_obfs_mode or nil,
			mode = (snell_ver == 6 and node.snell_mode and node.snell_mode ~= "") and node.snell_mode or nil,
		}
	end

	if node.protocol == "direct" then
		local dp = api.trim(tostring(node.d_protocol or "")):lower()
		protocol_table = {
			network = (dp == "tcp" or dp == "udp") and dp or nil,
			override_address = node.d_address,
			override_port = tonumber(node.d_port)
		}
	end

	if not protocol_table and not (node.protocol == "wireguard" and has_wireguard_tag) then
		return nil
	end
	if protocol_table then
		for key, value in pairs(protocol_table) do
			inbound[key] = value
		end
	end

	if node.protocol == "wireguard" or (node.protocol == "masque" and not is_sb_extended) then
		table.insert(endpoints, inbound)
	elseif not (node.protocol == "masque" and is_sb_extended) then
		table.insert(inbounds, inbound)
	end

	local route = {
		rules = {
			{
				ip_is_private = true,
				action = node.accept_lan == "1" and "route" or "reject",
				outbound = node.accept_lan == "1" and "direct" or nil

			}
		}
	}

	if node.outbound_node then
		local outbound = nil
		if node.outbound_node == "_iface" and node.outbound_node_iface then
			local safe_if = register_outbound_iface(node.outbound_node_iface)
			if safe_if then
				outbound = {
					type = "direct",
					tag = "outbound",
					bind_interface = safe_if,
					routing_mark = 255,
				}
			end
		else
			local outbound_node_t = api.uci_get_c(node.outbound_node)
			if node.outbound_node == "_socks" or node.outbound_node == "_http" then
				outbound_node_t = {
					type = node.type,
					protocol = node.outbound_node:gsub("_", ""),
					address = node.outbound_node_address,
					port = tonumber(node.outbound_node_port),
					username = (node.outbound_node_username and node.outbound_node_username ~= "") and node.outbound_node_username or nil,
					password = (node.outbound_node_password and node.outbound_node_password ~= "") and node.outbound_node_password or nil,
				}
			end
			outbound = require("luci.kwall.util_sing-box").gen_outbound(nil, outbound_node_t, "outbound")
		end
		if outbound then
			route.final = outbound.tag
			table.insert(outbounds, 1, outbound)
		end
	end

	if is_sb_extended then
		local next_final = route.final or "direct"
		local bw_speed = normalize_bandwidth_speed(node.limit_bandwidth)
		if bw_speed then
			table.insert(outbounds, {
				type = "bandwidth-limiter",
				tag = "srv-bw-limit",
				strategy = "global",
				mode = "bidirectional",
				flow_keys = { "source_ip" },
				speed = bw_speed,
				route = { final = next_final },
			})
			next_final = "srv-bw-limit"
		end
		local max_conns = tonumber(node.limit_connections)
		if max_conns and max_conns > 0 then
			table.insert(outbounds, {
				type = "connection-limiter",
				tag = "srv-conn-limit",
				strategy = "connection",
				connection_type = "default",
				count = math.floor(max_conns),
				route = { final = next_final },
			})
			next_final = "srv-conn-limit"
		end
		if next_final ~= "direct" then
			route.final = next_final
		end
	end

	route.default_domain_resolver = {
		server = "direct"
	}

	local has_realm = (inbound and inbound.realm ~= nil)
	for _, ob in ipairs(outbounds) do
		if ob.realm ~= nil then
			has_realm = true
		end
	end

	local dns = {
		servers = {{
			type = "local",
			tag = "direct",
			prefer_go = true
		}},
		rules = {}
	}

	for _, v in pairs(GLOBAL.DNS_SERVER) do
		local srv = api.clone(v.server)
		-- Server config uses an empty direct outbound; dial directly without detour to empty direct.
		srv.detour = nil
		table.insert(dns.servers, srv)
		table.insert(dns.rules, 1, {
			action = "route",
			server = srv.tag,
			disable_cache = false,
			domain = v.domain,
		})
	end
	if next(GLOBAL.DNS_HOSTNAME) then
		local hostname = {}
		for line, _ in pairs(GLOBAL.DNS_HOSTNAME) do
			table.insert(hostname, line)
		end
		table.insert(dns.rules, 1, {
			action = "route",
			query_type = { "A", "AAAA" },
			domain = hostname,
			server = "direct"
		})
	end

	add_ech_dns(dns, outbounds, nil)
	if #dns.rules == 0 then
		dns.rules = nil
	end

	for index, value in ipairs(outbounds) do
		if value.server and not api.datatypes.hostname(value.server) and not value.realm
			and value.domain_resolver and value.domain_resolver.server ~= ECH_DNS_TAG then
			value.domain_resolver = nil
		end
		for k, _ in pairs(outbounds[index]) do
			if k:find("_") == 1 then
				outbounds[index][k] = nil
			end
		end
	end

	extract_endpoints(outbounds, endpoints)

	local config = {
		log = {
			disabled = (not node or node.log == "0") and true or false,
			level = get_log_level(node.loglevel) or "info",
			timestamp = true,
			--output = logfile,
		},
		dns = dns,
		endpoints = (#endpoints > 0) and endpoints or nil,
		inbounds = (#inbounds > 0) and inbounds or nil,
		outbounds = outbounds,
		route = route,
		services = is_sb_extended and {
			{
				type = "oom-killer",
				tag = "oom-killer",
				memory_limit = select(5, get_adaptive_mem_profile()),
			}
		} or nil,
		http_clients = has_realm and {
			{
				tag = "direct_http_client"
			}
		} or nil
	}

	return config
end

local function is_lua_array(t)
	if type(t) ~= "table" or next(t) == nil then return false end
	local cnt = 0
	for k, _ in pairs(t) do
		if type(k) ~= "number" or k < 1 or math.floor(k) ~= k then
			return false
		end
		cnt = cnt + 1
	end
	return cnt == #t
end

local function deep_clone_tbl(v)
	if type(v) ~= "table" then return v end
	local out = {}
	for k, sub in pairs(v) do
		out[k] = deep_clone_tbl(sub)
	end
	return out
end

local function rfc7396_merge_objects(target, patch)
	if type(patch) ~= "table" or is_lua_array(patch) then
		return deep_clone_tbl(patch)
	end
	if type(target) ~= "table" or is_lua_array(target) then
		target = {}
	end
	for k, pv in pairs(patch) do
		if pv == "__delete__" then
			target[k] = nil
		elseif type(pv) == "table" and not is_lua_array(pv) and (next(pv) ~= nil) then
			target[k] = rfc7396_merge_objects(target[k], pv)
		else
			target[k] = deep_clone_tbl(pv)
		end
	end
	return target
end

local PROTECTED_CORE_OB_TAGS = {
	["direct"] = true,
	["block"] = true,
	["dns-out"] = true,
}

local function merge_tagged_list(orig_list, patch_list, lock_tags)
	if type(patch_list) ~= "table" or not is_lua_array(patch_list) then
		return orig_list
	end
	local res = type(orig_list) == "table" and orig_list or {}
	local by_tag = {}
	for idx, item in ipairs(res) do
		if type(item) == "table" and type(item.tag) == "string" and item.tag ~= "" then
			by_tag[item.tag] = idx
		end
	end
	for _, pitem in ipairs(patch_list) do
		if type(pitem) == "table" and type(pitem.tag) == "string" and pitem.tag ~= "" then
			if not (lock_tags and lock_tags[pitem.tag]) then
				local eidx = by_tag[pitem.tag]
				if eidx then
					if pitem.__delete__ == true then
						table.remove(res, eidx)
						by_tag = {}
						for ni, nit in ipairs(res) do
							if type(nit) == "table" and type(nit.tag) == "string" then by_tag[nit.tag] = ni end
						end
					else
						res[eidx] = rfc7396_merge_objects(res[eidx], pitem)
					end
				elseif pitem.__delete__ ~= true then
					res[#res + 1] = deep_clone_tbl(pitem)
					by_tag[pitem.tag] = #res
				end
			end
		end
	end
	return res
end

local function clone_without_delete_sentinels(v)
	if type(v) ~= "table" then return v end
	if is_lua_array(v) then
		local arr = {}
		for i = 1, #v do
			if v[i] ~= "__delete__" then
				arr[#arr + 1] = clone_without_delete_sentinels(v[i])
			end
		end
		return arr
	end
	local out = {}
	for k, sub in pairs(v) do
		if sub ~= "__delete__" then
			out[k] = clone_without_delete_sentinels(sub)
		end
	end
	return out
end

local function fill_missing_defaults_objects(target, defaults_tbl)
	if type(defaults_tbl) ~= "table" or is_lua_array(defaults_tbl) then
		return target
	end
	if type(target) ~= "table" or is_lua_array(target) then
		return clone_without_delete_sentinels(defaults_tbl)
	end
	for k, v in pairs(defaults_tbl) do
		if v ~= "__delete__" then
			if target[k] == nil then
				target[k] = clone_without_delete_sentinels(v)
			elseif type(v) == "table" and not is_lua_array(v) and type(target[k]) == "table" and not is_lua_array(target[k]) then
				target[k] = fill_missing_defaults_objects(target[k], v)
			end
		end
	end
	return target
end

local function append_missing_tagged_defaults(base_list, defaults_list, protected_set)
	if type(defaults_list) ~= "table" or not is_lua_array(defaults_list) then return base_list end
	local out = type(base_list) == "table" and base_list or {}
	local existing_tags = {}
	for _, item in ipairs(out) do
		if type(item) == "table" and type(item.tag) == "string" and item.tag ~= "" then
			existing_tags[item.tag] = true
		end
	end
	for _, pitem in ipairs(defaults_list) do
		if type(pitem) == "table" and type(pitem.tag) == "string" and pitem.tag ~= "" and pitem.__delete__ ~= true then
			if not (protected_set and protected_set[pitem.tag]) and not existing_tags[pitem.tag] then
				out[#out + 1] = clone_without_delete_sentinels(pitem)
				existing_tags[pitem.tag] = true
			end
		end
	end
	return out
end

function apply_protected_singbox_override(config, raw_patch, mode)
	local merge_mode = (tostring(mode or "override") == "defaults") and "defaults" or "override"
	local ok_p, patch = pcall(jsonc.parse, raw_patch)
	if not ok_p or type(patch) ~= "table" or is_lua_array(patch) then
		return config
	end
	-- Snapshot KWall kernel/daemon contract invariants before applying user Merge-Patch
	local saved_inbounds = deep_clone_tbl(config.inbounds)
	local saved_log_output = config.log and config.log.output or nil
	local saved_capi_ctrl = config.experimental and config.experimental.clash_api and config.experimental.clash_api.external_controller or nil
	local saved_capi_sec = config.experimental and config.experimental.clash_api and config.experimental.clash_api.secret or nil
	local saved_core_obs = {}
	for _, ob in ipairs(config.outbounds or {}) do
		if type(ob) == "table" and ob.tag and PROTECTED_CORE_OB_TAGS[ob.tag] then
			saved_core_obs[ob.tag] = deep_clone_tbl(ob)
		end
	end

	-- Extract tag-merged arrays & optional route/dns prepend_rules before generic RFC 7396 merge
	local patch_copy = deep_clone_tbl(patch)
	local patch_obs = patch_copy.outbounds
	local patch_eps = patch_copy.endpoints
	local patch_rsets = (type(patch_copy.route) == "table") and patch_copy.route.rule_set or nil
	local prepend_route_rules = (type(patch_copy.route) == "table" and is_lua_array(patch_copy.route.prepend_rules)) and patch_copy.route.prepend_rules or nil
	local prepend_dns_rules = (type(patch_copy.dns) == "table" and is_lua_array(patch_copy.dns.prepend_rules)) and patch_copy.dns.prepend_rules or nil

	patch_copy.inbounds = nil
	patch_copy.outbounds = nil
	patch_copy.endpoints = nil
	if type(patch_copy.route) == "table" then
		patch_copy.route.rule_set = nil
		patch_copy.route.prepend_rules = nil
		if next(patch_copy.route) == nil then patch_copy.route = nil end
	end
	if type(patch_copy.dns) == "table" then
		patch_copy.dns.prepend_rules = nil
		if next(patch_copy.dns) == nil then patch_copy.dns = nil end
	end

	if merge_mode == "defaults" then
		config = fill_missing_defaults_objects(config, patch_copy)
		if patch_obs then
			config.outbounds = append_missing_tagged_defaults(config.outbounds, patch_obs, PROTECTED_CORE_OB_TAGS)
		end
		if patch_eps then
			config.endpoints = append_missing_tagged_defaults(config.endpoints, patch_eps, nil)
		end
		if patch_rsets and type(config.route) == "table" then
			config.route.rule_set = append_missing_tagged_defaults(config.route.rule_set, patch_rsets, nil)
		end
	else
		config = rfc7396_merge_objects(config, patch_copy)
		if patch_obs then
			config.outbounds = merge_tagged_list(config.outbounds, patch_obs, PROTECTED_CORE_OB_TAGS)
		end
		if patch_eps then
			config.endpoints = merge_tagged_list(config.endpoints, patch_eps, nil)
		end
		if patch_rsets and type(config.route) == "table" then
			config.route.rule_set = merge_tagged_list(config.route.rule_set, patch_rsets, nil)
		end
	end
	if prepend_route_rules and type(config.route) == "table" and type(config.route.rules) == "table" then
		local insert_idx = 1
		while insert_idx <= #config.route.rules do
			local act = config.route.rules[insert_idx] and config.route.rules[insert_idx].action
			if act == "sniff" or act == "hijack-dns" then
				insert_idx = insert_idx + 1
			else
				break
			end
		end
		for i = #prepend_route_rules, 1, -1 do
			table.insert(config.route.rules, insert_idx, deep_clone_tbl(prepend_route_rules[i]))
		end
	end
	if prepend_dns_rules and type(config.dns) == "table" and type(config.dns.rules) == "table" then
		for i = #prepend_dns_rules, 1, -1 do
			table.insert(config.dns.rules, 1, deep_clone_tbl(prepend_dns_rules[i]))
		end
	end

	-- Unconditionally restore KWall kernel/daemon contract invariants
	config.inbounds = saved_inbounds
	if saved_log_output then
		config.log = type(config.log) == "table" and config.log or {}
		config.log.output = saved_log_output
	end
	if saved_capi_ctrl then
		config.experimental = type(config.experimental) == "table" and config.experimental or {}
		config.experimental.clash_api = type(config.experimental.clash_api) == "table" and config.experimental.clash_api or {}
		config.experimental.clash_api.external_controller = saved_capi_ctrl
		config.experimental.clash_api.secret = saved_capi_sec
	end
	config.outbounds = type(config.outbounds) == "table" and config.outbounds or {}
	for tag, orig_ob in pairs(saved_core_obs) do
		local restored = false
		for idx, ob in ipairs(config.outbounds) do
			if type(ob) == "table" and ob.tag == tag then
				config.outbounds[idx] = orig_ob
				restored = true
				break
			end
		end
		if not restored then
			config.outbounds[#config.outbounds + 1] = orig_ob
		end
	end
	return config
end

function gen_config(var)
	var = var or {}
	if not assert_singbox_version(var["no_run"]) then
		return nil
	end
	reset_global_state(var["no_run"])
	local flag = var["flag"]
	local log_enabled = var["log"] or "0"
	local loglevel = var["loglevel"] or "warn"
	local logfile = var["logfile"] or "/dev/null"
	local node_id = var["node"]
	local server_host = var["server_host"]
	local server_port = var["server_port"]
	local tcp_proxy_way = var["tcp_proxy_way"]
	local redir_port = var["redir_port"]
	local local_socks_address = var["local_socks_address"] or "0.0.0.0"
	local local_socks_port = var["local_socks_port"]
	local local_socks_mixed = var["local_socks_mixed"]
	local local_socks_username = var["local_socks_username"]
	local local_socks_password = var["local_socks_password"]
	local local_http_address = var["local_http_address"] or "0.0.0.0"
	local local_http_port = var["local_http_port"]
	local local_http_username = var["local_http_username"]
	local local_http_password = var["local_http_password"]
	local dns_listen_port = var["dns_listen_port"]
	local direct_dns_listen_port = var["direct_dns_listen_port"]
	local realip_dns_listen_port = var["realip_dns_listen_port"]
	local direct_dns_port = var["direct_dns_port"]
	local direct_dns_udp_server = var["direct_dns_udp_server"]
	local direct_dns_tcp_server = var["direct_dns_tcp_server"]
	local direct_dns_doh = var["direct_dns_doh"]
	local direct_dns_http3 = var["direct_dns_http3"]
	local bootstrap_dns_server = var["bootstrap_dns_server"]
	local direct_dns_query_strategy = var["direct_dns_query_strategy"]
	local direct_dns_client_ip = var["direct_dns_client_ip"]
	local remote_dns_udp_server = var["remote_dns_udp_server"]
	local remote_dns_udp_port = var["remote_dns_udp_port"]
	local remote_dns_quic = var["remote_dns_quic"]
	local remote_dns_tcp_server = var["remote_dns_tcp_server"]
	local remote_dns_tcp_port = var["remote_dns_tcp_port"]
	local remote_dns_tls = var["remote_dns_tls"]
	local remote_dns_doh = var["remote_dns_doh"]
	local remote_dns_http3 = var["remote_dns_http3"]
	local remote_dns_client_ip = var["remote_dns_client_ip"]
	local remote_dns_query_strategy = var["remote_dns_query_strategy"]
	local remote_dns_fake = var["remote_dns_fake"]
	local remote_rewrite_ttl = var["remote_rewrite_ttl"] or "30"
	local dns_cache = var["dns_cache"]
	local dns_socks_address = var["dns_socks_address"]
	local dns_socks_port = var["dns_socks_port"]
	local tcp_proxy_drop_ports = var["tcp_proxy_drop_ports"]
	local udp_proxy_drop_ports = var["udp_proxy_drop_ports"]
	local run_in_global = var["run_in_global"]
	local chn_list = var["chn_list"]
	local use_direct_list = var["use_direct_list"]
	local use_proxy_list = var["use_proxy_list"]
	local use_block_list = var["use_block_list"]

	local dns_domain_rules = {}
	local dns = nil
	local inbounds = {}
	local outbounds = {}
	local rule_set_table = {}
	local COMMON = {}
	local inner_fakedns = nil
	local hosts_predefined = nil

	local singbox_settings = api.uci_get_c("@global_singbox[0]") or {}

	local route = {
		rules = {}
	}

	local experimental = nil

	local function add_rule_set(tab)
		if tab and next(tab) and tab.tag and not rule_set_table[tab.tag] then
			if tab.type == "local" and type(tab.path) == "string" and tab.path ~= "" then
				if not ((fs.stat(tab.path, "size") or 0) > 0) then
					fs.mkdirr("/tmp/etc/kwall_tmp")
					local empty_rs = "/tmp/etc/kwall_tmp/empty_ruleset.json"
					if not ((fs.stat(empty_rs, "size") or 0) > 0) then
						fs.writefile(empty_rs, '{"version":1,"rules":[]}')
					end
					if not NO_RUN and run_in_global then
						api.log("  ! 本地规则集缓存缺失 (" .. tostring(tab.path) .. ")，已临时挂载空占位集保障冷启动不断网")
					end
					local safe_tab = api.clone(tab)
					safe_tab.format = "source"
					safe_tab.path = empty_rs
					rule_set_table[tab.tag] = safe_tab
					return
				end
			end
			rule_set_table[tab.tag] = tab
		end
	end

	local get_node_by_id, gen_urltest_outbound, set_outbound_detour, gen_outbound_get_tag

	if node_id then
		local node = api.uci_get_c(node_id)
		if node then
			if server_host and server_port then
				node.address = server_host
				node.port = server_port
			end
			if run_in_global and node.protocol == "_shunt" and api.get_cache_var("FAILOVER_SHUNT_NODE") == node_id then
				if api.get_cache_var("FAILOVER_BACKEND") ~= "clash_api" then
					node.default_node = "socks_failover"
					node.default_fallback_nodes = nil
					node.default_proxy_tag = nil
				end
			end
		end

		if local_socks_port then
			local inbound = {
				type = (local_socks_mixed == "1") and "mixed" or "socks",
				tag = "socks-in",
				listen = local_socks_address,
				listen_port = tonumber(local_socks_port),
			}
			if local_socks_username and local_socks_password and local_socks_username ~= "" and local_socks_password ~= "" then
				inbound.users = {
					{
						username = local_socks_username,
						password = local_socks_password
					}
				}
			end
			table.insert(inbounds, inbound)
			table.insert(route.rules, build_inbound_sniff_rule(inbound.tag, false))
		end

		if local_http_port then
			local inbound = {
				type = "http",
				tag = "http-in",
				listen = local_http_address,
				listen_port = tonumber(local_http_port)
			}
			if local_http_username and local_http_password and local_http_username ~= "" and local_http_password ~= "" then
				inbound.users = {
					{
						username = local_http_username,
						password = local_http_password
					}
				}
			end
			table.insert(inbounds, inbound)
		end

		local auto_udp_nat_max, auto_mem_limit
		if not NO_RUN then
			auto_udp_nat_max, auto_mem_limit = get_adaptive_mem_profile()
		end
		local tun_mode = var["tun_mode"]
		if tun_mode ~= "tun_hybrid" and tun_mode ~= "tun_full" then
			tun_mode = nil
		end
		if redir_port then
			local want_tun_v6 = (api.uci_get_c("@global_forwarding[0]", "ipv6_tproxy") == "1")
			if tun_mode == "tun_full" then
				local tun_addrs = select_conflict_free_tun_addrs(want_tun_v6, NO_RUN and "" or nil)
				table.insert(inbounds, {
					type = "tun",
					tag = "kwl-tun",
					interface_name = "kwl-tun",
					address = tun_addrs,
					mtu = 1480,
					auto_route = false,
					strict_route = false,
					exclude_mptcp = is_sb_extended and true or nil,
					udp_mapping = is_sb_extended and "endpoint_independent" or nil,
					udp_filtering = is_sb_extended and "endpoint_independent" or nil,
					udp_nat_max = auto_udp_nat_max,
					stack = (not version_ge_1_15_0) and "mixed" or nil,
				})
				table.insert(route.rules, build_inbound_sniff_rule("kwl-tun", false))
			elseif tun_mode == "tun_hybrid" then
				local inbound_redir = {
					type = (tcp_proxy_way == "tproxy") and "tproxy" or "redirect",
					tag = (tcp_proxy_way == "tproxy") and "tproxy" or "redirect_tcp",
					listen = "::",
					listen_port = tonumber(redir_port),
					network = (tcp_proxy_way == "tproxy") and "tcp" or nil,
				}
				table.insert(inbounds, inbound_redir)
				table.insert(route.rules, build_inbound_sniff_rule(inbound_redir.tag, false))
				local tun_addrs = select_conflict_free_tun_addrs(want_tun_v6, NO_RUN and "" or nil)
				table.insert(inbounds, {
					type = "tun",
					tag = "kwl-tun",
					interface_name = "kwl-tun",
					address = tun_addrs,
					mtu = 1480,
					auto_route = false,
					strict_route = false,
					exclude_mptcp = is_sb_extended and true or nil,
					udp_mapping = is_sb_extended and "endpoint_independent" or nil,
					udp_filtering = is_sb_extended and "endpoint_independent" or nil,
					udp_nat_max = auto_udp_nat_max,
					stack = (not version_ge_1_15_0) and "mixed" or nil,
				})
				table.insert(route.rules, build_inbound_sniff_rule("kwl-tun", false))
			else
				local inbound_tproxy = {
					type = "tproxy",
					tag = "tproxy",
					listen = "::",
					listen_port = tonumber(redir_port),
					udp_mapping = is_sb_extended and "endpoint_independent" or nil,
					udp_filtering = is_sb_extended and "endpoint_independent" or nil,
					udp_nat_max = auto_udp_nat_max,
				}
				if tcp_proxy_way ~= "tproxy" then
					local inbound = {
						type = "redirect",
						tag = "redirect_tcp",
						listen = "::",
						listen_port = tonumber(redir_port),
					}
					table.insert(inbounds, inbound)
					table.insert(route.rules, build_inbound_sniff_rule(inbound.tag, false))

					inbound_tproxy.tag = "tproxy_udp"
					inbound_tproxy.network = "udp"
				end

				table.insert(inbounds, inbound_tproxy)
				table.insert(route.rules, build_inbound_sniff_rule(inbound_tproxy.tag, inbound_tproxy.network == "udp"))
			end

			-- Router-Side LAN Browser Private-DoH Reject (Opt-In, scoped strictly to LAN transparent inbounds + TCP/UDP 443/853)
			if api.get_effective_browser_doh_domains then
				local bdoh_on, bdoh_domains = api.get_effective_browser_doh_domains()
				if bdoh_on and type(bdoh_domains) == "table" and #bdoh_domains > 0 then
					local lan_trans_tags = {}
					for _, ib in ipairs(inbounds) do
						if ib.tag == "kwl-tun" or ib.tag == "redirect_tcp" or ib.tag == "tproxy" or ib.tag == "tproxy_udp" then
							lan_trans_tags[#lan_trans_tags + 1] = ib.tag
						end
					end
					if #lan_trans_tags > 0 then
						table.insert(route.rules, {
							inbound = lan_trans_tags,
							port = { 443, 853 },
							domain_suffix = bdoh_domains,
							action = "reject",
						})
					end
				end
			end
		end

		local rules = {}
		local sub_group_chain_map = {}
		api.uci_foreach_c("subscribe_list", function(sc)
			local grmk = api.trim(tostring(sc.remark or "")):lower()
			local gcp = api.trim(tostring(sc.chain_proxy or ""))
			if grmk ~= "" and gcp ~= "" then
				sub_group_chain_map[grmk] = {
					chain_proxy = gcp,
					preproxy_node = api.trim(tostring(sc.preproxy_node or "")),
					to_node = api.trim(tostring(sc.to_node or "")),
					outbound_iface = api.trim(tostring(sc.outbound_iface or "")),
				}
			end
		end)

		get_node_by_id = function(node_id)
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
					type = "sing-box",
					protocol = "socks",
					address = "127.0.0.1",
					port = section.port,
					username = use_auth and section.username or nil,
					password = use_auth and section.password or nil,
					uot = section.uot or "1"
				}
			end
			if section[".type"] == "nodes" then
				local cloned = api.clone(section)
				if (not cloned.chain_proxy or cloned.chain_proxy == "") and not (cloned.protocol and cloned.protocol:find("^_")) then
					local gkey = api.trim(tostring(cloned.group or "")):lower()
					local gch = (gkey ~= "") and sub_group_chain_map[gkey] or nil
					if gch then
						if gch.chain_proxy == "warp" then
							cloned.chain_proxy = "warp"
						elseif gch.chain_proxy == "1" and gch.preproxy_node ~= "" and gch.preproxy_node ~= cloned[".name"] then
							local psec = api.uci_get_c(gch.preproxy_node)
							if psec and api.trim(tostring(psec.group or "")):lower() ~= gkey then
								cloned.chain_proxy = "1"
								cloned.preproxy_node = gch.preproxy_node
							end
						elseif gch.chain_proxy == "2" and gch.to_node ~= "" and gch.to_node ~= cloned[".name"] then
							local tsec = api.uci_get_c(gch.to_node)
							if tsec and api.trim(tostring(tsec.group or "")):lower() ~= gkey then
								cloned.chain_proxy = "2"
								cloned.to_node = gch.to_node
							end
						elseif gch.chain_proxy == "3" and gch.outbound_iface ~= "" and (not cloned.iface or cloned.iface == "") then
							cloned.iface = gch.outbound_iface
						end
					end
				end
				return cloned
			end
			return nil
		end

		local _URLTEST_STACK = {}
		gen_urltest_outbound = function(_node)
			local urltest_id = _node[".name"]
			if not urltest_id or _URLTEST_STACK[urltest_id] then
				return nil
			end
			local is_fb_group = is_sb_extended and (_node.urltest_group_type == "fallback")
			local urltest_tag = (is_fb_group and "fallback-" or "urltest-") .. urltest_id
			-- existing urltest
			for _, v in ipairs(outbounds) do
				if v.tag == urltest_tag then
					return v, true
				end
			end
			_URLTEST_STACK[urltest_id] = true
			-- new urltest
			local ut_nodes
			if _node.node_add_mode and _node.node_add_mode == "batch" then
				ut_nodes = api.get_batch_nodes(_node)
			else
				ut_nodes = _node.urltest_node
			end

			if not NO_RUN and run_in_global then
				api.log("  - 加载 Sing-Box " .. (is_fb_group and "Fallback" or "URLTest") .. " 节点【" .. (_node.remarks or "") .. "】，子节点数量：" .. #(ut_nodes or {}))
			end

			local valid_nodes = {}
			local valid_node_tags = {}
			local remark_by_out_tag = {}
			for i = 1, #(ut_nodes or {}) do
				local ut_node_id = ut_nodes[i]
				local ut_node_tag = "ut-" .. ut_node_id
				local outboundTag
				for _, outbound in ipairs(outbounds) do
					if string.sub(outbound.tag, 1, #ut_node_tag) == ut_node_tag then
						outboundTag = outbound.tag
						break
					end
				end
				if not outboundTag then
					outboundTag = gen_outbound_get_tag(flag, ut_node_id, ut_node_tag, build_proxy_tls_opts(singbox_settings))
				end
				if outboundTag and not valid_node_tags[outboundTag] then
					valid_node_tags[outboundTag] = true
					valid_nodes[#valid_nodes + 1] = outboundTag
					local sub_sec = api.uci_get_c(ut_node_id)
					remark_by_out_tag[outboundTag] = tostring((sub_sec and sub_sec.remarks) or outboundTag)
				end
			end
			if #valid_nodes == 0 then
				local em_fb = api.get_first_normal_node and api.get_first_normal_node(urltest_id) or nil
				if em_fb and em_fb[".name"] then
					local fb_tag = gen_outbound_get_tag(flag, em_fb[".name"], "ut-" .. em_fb[".name"], build_proxy_tls_opts(singbox_settings))
					if fb_tag then
						valid_nodes[1] = fb_tag
						remark_by_out_tag[fb_tag] = tostring(em_fb.remarks or fb_tag)
						if not NO_RUN and run_in_global then
							api.log("  ! 策略组【" .. (_node.remarks or urltest_id) .. "】动态匹配为空，已临时回退至可用节点【" .. (em_fb.remarks or em_fb[".name"]) .. "】防止核心启动中断")
						end
					end
				end
			end
			_URLTEST_STACK[urltest_id] = nil
			if #valid_nodes == 0 then return nil end
			if is_fb_group then
				local bl_t = api.format_go_time(_node.fallback_blacklist_timeout)
				return {
					type = "fallback",
					tag = urltest_tag,
					outbounds = valid_nodes,
					blacklist_timeout = (bl_t ~= "0s") and bl_t or "1m",
				}
			end
			local ut_probe_url = api.get_probe_url()
			local ut_interval = (api.format_go_time(_node.urltest_interval) ~= "0s") and api.format_go_time(_node.urltest_interval) or "3m"
			local ut_tol = (_node.urltest_tolerance and tonumber(_node.urltest_tolerance) > 0) and tonumber(_node.urltest_tolerance) or 50
			local ut_idle = (api.format_go_time(_node.urltest_idle_timeout) ~= "0s") and api.format_go_time(_node.urltest_idle_timeout) or "30m"
			local ut_intr = (_node.urltest_interrupt_exist_connections == "true" or _node.urltest_interrupt_exist_connections == "1") and true or false
			local wrap_pin_shell = (run_in_global and not NO_RUN and #valid_nodes >= 1)
			local inner_auto_tag = wrap_pin_shell and ("ut-auto-" .. urltest_id) or urltest_tag
			local prio_rule = is_sb_extended and api.trim(tostring(_node.urltest_priority_filter or "")) or ""
			local auto_outbound = nil
			if prio_rule ~= "" and #valid_nodes >= 2 and type(api.match_node_rule) == "function" then
				local tier1_tags, tier2_tags = {}, {}
				for _, vtag in ipairs(valid_nodes) do
					if api.match_node_rule(remark_by_out_tag[vtag] or vtag, prio_rule) then
						tier1_tags[#tier1_tags + 1] = vtag
					else
						tier2_tags[#tier2_tags + 1] = vtag
					end
				end
				if #tier1_tags >= 1 and #tier2_tags >= 1 then
					local t1_tag = "ut-t1-" .. urltest_id
					local t2_tag = "ut-t2-" .. urltest_id
					table.insert(outbounds, {
						type = "urltest",
						tag = t1_tag,
						outbounds = tier1_tags,
						url = ut_probe_url,
						interval = ut_interval,
						tolerance = ut_tol,
						idle_timeout = ut_idle,
						interrupt_exist_connections = ut_intr,
					})
					table.insert(outbounds, {
						type = "urltest",
						tag = t2_tag,
						outbounds = tier2_tags,
						url = ut_probe_url,
						interval = ut_interval,
						tolerance = ut_tol,
						idle_timeout = ut_idle,
						interrupt_exist_connections = ut_intr,
					})
					auto_outbound = {
						type = "fallback",
						tag = inner_auto_tag,
						outbounds = { t1_tag, t2_tag },
						blacklist_timeout = "1m",
					}
					if not NO_RUN and run_in_global then
						api.log(string.format("  - 策略组【%s】启用双梯队容灾选路（主力梯队 %d 个 -> 备用梯队 %d 个）", (_node.remarks or urltest_id), #tier1_tags, #tier2_tags))
					end
				end
			end
			if not auto_outbound then
				auto_outbound = {
					type = "urltest",
					tag = inner_auto_tag,
					outbounds = valid_nodes,
					url = ut_probe_url,
					interval = ut_interval,
					tolerance = ut_tol,
					idle_timeout = ut_idle,
					interrupt_exist_connections = ut_intr,
				}
			end
			if wrap_pin_shell then
				table.insert(outbounds, auto_outbound)
				local sel_all = { inner_auto_tag }
				for _, vtag in ipairs(valid_nodes) do
					sel_all[#sel_all + 1] = vtag
				end
				return {
					type = "selector",
					tag = urltest_tag,
					outbounds = sel_all,
					default = inner_auto_tag,
					interrupt_exist_connections = false,
				}
			end
			return auto_outbound
		end

		set_outbound_detour = function(node, outbound, outbounds_table)
			if not node or not outbound or not outbounds_table then return nil end
			local default_outTag = outbound.tag
			local last_insert_outbound

			if node.shadowtls == "1" then
				local st_ver = tostring(node.shadowtls_version or "")
				local _node = {
					type = "sing-box",
					protocol = "shadowtls",
					shadowtls_version = st_ver,
					password = (st_ver == "2" or st_ver == "3") and node.shadowtls_password or nil,
					address = node.address,
					port = node.port,
					tls = "1",
					tls_serverName = node.shadowtls_serverName,
					tls_allowInsecure = node.tls_allowInsecure,
					alpn = node.alpn,
					utls = node.shadowtls_utls,
					fingerprint = node.shadowtls_fingerprint
				}
				local shadowtls_outbound = gen_outbound(nil, _node, outbound.tag .. "_shadowtls")
				if shadowtls_outbound then
					last_insert_outbound = shadowtls_outbound
					outbound.detour = outbound.tag .. "_shadowtls"
					if node.protocol == "shadowsocks" then
						outbound.server = nil
						outbound.server_port = nil
					end
				end
			end

			local cur_nid = tostring(node[".name"] or "")
			if node.chain_proxy == "1" and node.preproxy_node then
				if outbound["_flag_proxy_tag"] then
					--Ignore
				elseif _CHAIN_DEPTH >= 1 or _CHAIN_VISITED_STACK[node.preproxy_node] or node.preproxy_node == cur_nid then
					if not NO_RUN then
						api.log(string.format("跳过链式代理环路或超深跳板: %s -> %s", cur_nid, tostring(node.preproxy_node)))
					end
				else
					local preproxy_node = get_node_by_id(node.preproxy_node)
					if preproxy_node then
						local preproxy_outbound, exist
						_CHAIN_VISITED_STACK[cur_nid] = true
						_CHAIN_DEPTH = _CHAIN_DEPTH + 1
						local ok_p, r1, r2 = pcall(function()
							if preproxy_node.protocol == "_urltest" then
								return gen_urltest_outbound(preproxy_node)
							else
								return gen_outbound(node[".name"], preproxy_node)
							end
						end)
						_CHAIN_DEPTH = _CHAIN_DEPTH - 1
						_CHAIN_VISITED_STACK[cur_nid] = nil
						if ok_p then
							preproxy_outbound, exist = r1, r2
						end
						if preproxy_outbound and not preproxy_outbound.detour then
							outbound.tag = preproxy_outbound.tag .. " -> " .. outbound.tag
							outbound.detour = preproxy_outbound.tag
							if not exist then
								last_insert_outbound = preproxy_outbound
							end
							default_outTag = outbound.tag
						end
					end
				end
			end
			if node.chain_proxy == "warp" and is_sb_extended and has_wireguard_tag and outbound.type ~= "warp" and outbound.type ~= "masque" then
				local warp_chain_tag = outbound.tag .. " -> WARP"
				for _, o in ipairs(outbounds_table) do
					if o.tag == warp_chain_tag then return warp_chain_tag, last_insert_outbound end
				end
				table.insert(outbounds_table, {
					type = "warp",
					tag = warp_chain_tag,
					mtu = 1280,
					detour = outbound.tag,
					profile = { detour = outbound.tag },
				})
				default_outTag = warp_chain_tag
			end
			if node.chain_proxy == "2" and node.to_node then
				if _CHAIN_DEPTH >= 1 or _CHAIN_VISITED_STACK[node.to_node] or node.to_node == cur_nid then
					if not NO_RUN then
						api.log(string.format("跳过落地代理环路或超深跳板: %s -> %s", cur_nid, tostring(node.to_node)))
					end
				else
					local to_node = get_node_by_id(node.to_node)
					if to_node then
						-- Landing Node not support use special node.
						if to_node.protocol and to_node.protocol:find("^_") then
							to_node = nil
						end
					end
					if to_node then
						local chained_tag = outbound.tag .. " -> " .. to_node[".name"] .. (to_node.remarks and ":" .. to_node.remarks or "")
						for _, o in ipairs(outbounds_table) do
							if o.tag == chained_tag then return chained_tag, last_insert_outbound end
						end
						local to_outbound
						_CHAIN_VISITED_STACK[cur_nid] = true
						_CHAIN_DEPTH = _CHAIN_DEPTH + 1
						local ok_t, tr = pcall(function()
							if to_node.type ~= "sing-box" then
								local tag = to_node[".name"]
								local new_port = api.get_new_port()
								table.insert(inbounds, {
									type = "direct",
									tag = tag,
									listen = "127.0.0.1",
									listen_port = new_port,
									override_address = to_node.address,
									override_port = tonumber(to_node.port),
								})
								table.insert(rules, 1, {
									action = "route",
									inbound = {tag},
									outbound = outbound.tag,
								})
								if to_node.tls_serverName == nil then
									to_node.tls_serverName = to_node.address
								end
								to_node.address = "127.0.0.1"
								to_node.port = new_port
								return gen_outbound(node[".name"], to_node, tag, {
									tag = tag,
								})
							else
								return gen_outbound(node[".name"], to_node)
							end
						end)
						_CHAIN_DEPTH = _CHAIN_DEPTH - 1
						_CHAIN_VISITED_STACK[cur_nid] = nil
						if ok_t then
							to_outbound = tr
						end
						if to_outbound and not to_outbound.detour then
							to_outbound.tag = outbound.tag .. " -> " .. to_outbound.tag
							if to_node.type == "sing-box" then
								to_outbound.detour = outbound.tag
							end
							table.insert(outbounds_table, to_outbound)
							default_outTag = to_outbound.tag
						end
					end
				end
			end
			if node.chain_proxy == "3" and node.outbound_iface then
				outbound.detour = nil
				outbound.bind_interface = node.outbound_iface
			end
			return default_outTag, last_insert_outbound
		end

		gen_outbound_get_tag = function(flag, node_id, tag, proxy_table)
			if not node_id or node_id == "nil" then return nil end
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
				local outbound, exist
				if node.protocol == "_urltest" then
					outbound, exist = gen_urltest_outbound(node)
					if exist and not node.chain_proxy then
						return outbound.tag
					end
				elseif node.protocol == "_iface" then
					local safe_if = register_outbound_iface(node.iface)
					if safe_if then
						outbound = {
							tag = tag,
							type = "direct",
							bind_interface = safe_if,
							routing_mark = 255,
						}
					end
				else
					for _, _outbound in ipairs(outbounds) do
						-- Avoid generating duplicate nested processes
						if _outbound["_flag_proxy_tag"] and _outbound["_flag_proxy_tag"]:find("socks <- " .. node[".name"], 1, true) then
							outbound = api.clone(_outbound)
							outbound.tag = tag
							break
						end
					end
					if not outbound then
						outbound = gen_outbound(flag, node, tag, proxy_table)
					end
				end
				if outbound then
					local default_outbound_tag, last_insert_outbound = set_outbound_detour(node, outbound, outbounds)
					if not exist then table.insert(outbounds, outbound) end
					if last_insert_outbound then
						table.insert(outbounds, last_insert_outbound)
					end
					return default_outbound_tag
				end
			end
		end

		local smart_selector_tag = nil
		if run_in_global and not NO_RUN and api.get_cache_var("FAILOVER_ACTIVE") == "1" and api.get_cache_var("FAILOVER_BACKEND") == "clash_api" then
			local api_port = api.get_cache_var("CLASH_API_PORT")
			local fo_port = tonumber(api.get_cache_var("FAILOVER_PORT") or "")
			local secret_file = api.TMP_PATH .. "/clash_api.secret"
			local api_secret = api.fs.access(secret_file) and api.trim(api.fs.readfile(secret_file) or "") or ""
			local fo_cur = api.get_cache_var("socks_failover") or api.get_cache_var("FAILOVER_MAIN_NODE") or ""
			if api_port and api_port ~= "" and fo_port and fo_port > 0 then
				local cands = api.get_clash_api_candidates(fo_cur)
				local sel_tags = {}
				local native_ids = {}
				local base_tls_opts = build_proxy_tls_opts(singbox_settings) or {}
				base_tls_opts.raw_tag = true
				local init_tag = nil
				for _, cid in ipairs(cands) do
					local cnode = get_node_by_id(cid)
					if cnode and api.is_singbox_hot_preloadable(cnode) then
						local mtag = "kwl-fo-" .. cid
						local gen_tag = gen_outbound_get_tag(flag, cid, mtag, api.clone(base_tls_opts))
						if gen_tag == mtag then
							sel_tags[#sel_tags + 1] = mtag
							native_ids[#native_ids + 1] = cid
							if cid == fo_cur then
								init_tag = mtag
							end
						end
					end
				end
				table.insert(outbounds, {
					type = "socks",
					tag = "kwl-smart-ext",
					server = "127.0.0.1",
					server_port = fo_port,
				})
				sel_tags[#sel_tags + 1] = "kwl-smart-ext"
				if not init_tag then
					init_tag = "kwl-smart-ext"
				end
				table.insert(outbounds, 1, {
					type = "selector",
					tag = "kwl-smart",
					outbounds = sel_tags,
					default = init_tag,
					interrupt_exist_connections = false,
				})
				if not experimental then experimental = {} end
				experimental.clash_api = {
					external_controller = "127.0.0.1:" .. tostring(api_port),
					secret = (api_secret ~= "") and api_secret or nil,
				}
				api.fs.mkdirr(api.TMP_PATH)
				api.fs.writefile(api.TMP_PATH .. "/clash_api_nodes.list", (#native_ids > 0) and (table.concat(native_ids, "\n") .. "\n") or "")
				smart_selector_tag = "kwl-smart"
			end
		elseif run_in_global and not NO_RUN then
			local api_port = api.get_cache_var("CLASH_API_PORT")
			if api_port and api_port ~= "" then
				local secret_file = api.TMP_PATH .. "/clash_api.secret"
				local api_secret = api.fs.access(secret_file) and api.trim(api.fs.readfile(secret_file) or "") or ""
				if not experimental then experimental = {} end
				experimental.clash_api = {
					external_controller = "127.0.0.1:" .. tostring(api_port),
					secret = (api_secret ~= "") and api_secret or nil,
				}
			end
		end

		if node and node.protocol == "_shunt" then
			inner_fakedns = node.fakedns or "0"
			local simple_util = require "luci.kwall.util_simple_shunt"
			local spl_res = simple_util.build_singbox_simple({
				flag = flag,
				node = node,
				outbounds = outbounds,
				rules = rules,
				dns_domain_rules = dns_domain_rules,
				add_rule_set = add_rule_set,
				get_node_by_id = get_node_by_id,
				gen_outbound_get_tag = gen_outbound_get_tag,
				singbox_settings = singbox_settings,
				redir_port = redir_port,
				tcp_proxy_way = tcp_proxy_way,
				tun_mode = tun_mode,
				local_socks_port = local_socks_port,
				tcp_proxy_drop_ports = tcp_proxy_drop_ports,
				udp_proxy_drop_ports = udp_proxy_drop_ports,
				no_run = NO_RUN,
				run_in_global = run_in_global,
				has_clash_api = (experimental and experimental.clash_api ~= nil) or false,
				smart_selector_tag = (api.get_cache_var("FAILOVER_SHUNT_NODE") == node_id) and smart_selector_tag or nil,
			})
			COMMON.default_outbound_tag = spl_res.default_outbound_tag
			COMMON.ruleset_download_tag = spl_res.download_detour_tag
			COMMON.has_remote_rs = spl_res.has_remote_rs
			COMMON.cn_dns_eval_rs_tag = spl_res.cn_dns_eval_rs_tag
			COMMON.need_neighbor = spl_res.need_neighbor
			if spl_res.default_fakedns then
				remote_dns_fake = true
			end
		elseif smart_selector_tag and api.get_cache_var("FAILOVER_TARGET") == "global" then
			COMMON.default_outbound_tag = smart_selector_tag
		else
			local tls_opts = build_proxy_tls_opts(singbox_settings)
			if run_in_global and not NO_RUN and experimental and experimental.clash_api and node and api.is_singbox_hot_preloadable(node) then
				local live_opts = api.clone(tls_opts or {})
				live_opts.raw_tag = true
				local cur_mtag = "kwl-live-" .. node_id
				local cur_gen = gen_outbound_get_tag(flag, node or node_id, cur_mtag, api.clone(live_opts))
				local sel_tags = {}
				if cur_gen == cur_mtag then
					sel_tags[#sel_tags + 1] = cur_mtag
					for _, cid in ipairs(api.get_live_switch_candidates(node_id)) do
						if cid ~= node_id then
							local mtag = "kwl-live-" .. cid
							if gen_outbound_get_tag(flag, cid, mtag, api.clone(live_opts)) == mtag then
								sel_tags[#sel_tags + 1] = mtag
							end
						end
					end
				end
				if #sel_tags >= 2 then
					table.insert(outbounds, 1, {
						type = "selector",
						tag = "kwl-live",
						outbounds = sel_tags,
						default = cur_mtag,
						interrupt_exist_connections = false,
					})
					COMMON.default_outbound_tag = "kwl-live"
				else
					COMMON.default_outbound_tag = cur_gen or gen_outbound_get_tag(flag, node or node_id, nil, tls_opts)
				end
			else
				COMMON.default_outbound_tag = gen_outbound_get_tag(flag, node or node_id, nil, tls_opts)
			end
		end

		local need_core_chn_fallback = (run_in_global and redir_port and not api.is_returnhome_mode()
			and chn_list == "direct"
			and (not node or node.protocol ~= "_shunt" or node.simple_takeover == "0")
			and COMMON.default_outbound_tag and COMMON.default_outbound_tag ~= "direct" and COMMON.default_outbound_tag ~= "block")
		local has_capi_steps = (run_in_global and not NO_RUN and experimental and experimental.clash_api ~= nil)
		local function wrap_scene_step(step_tag, target_out)
			if not has_capi_steps then return target_out end
			table.insert(outbounds, {
				type = "selector",
				tag = step_tag,
				outbounds = { target_out },
				default = target_out,
				interrupt_exist_connections = false,
			})
			return step_tag
		end
		local function split_dom_tokens(tok_list, cache_basename)
			local exact, suffix, keyword, regex = {}, {}, {}, {}
			local se, ss, sk, sr = {}, {}, {}, {}
			local saw_geosite = false
			for _, raw in ipairs(tok_list or {}) do
				local s = api.trim(tostring(raw or ""))
				if s ~= "" then
					if s:find("^geosite[/:]") then
						saw_geosite = true
					elseif s:find("^regexp:") then
						local v = api.trim(s:sub(8))
						if v ~= "" and not sr[v] then sr[v] = true; regex[#regex + 1] = v end
					elseif s:find("^full:") then
						local v = api.trim(s:sub(6)):lower()
						if v ~= "" and not se[v] then se[v] = true; exact[#exact + 1] = v end
					elseif s:find("^keyword:") then
						local v = api.trim(s:sub(9)):lower()
						if v ~= "" and not sk[v] then sk[v] = true; keyword[#keyword + 1] = v end
					else
						local v = s:lower():gsub("^domain:", ""):gsub("^%*%.", "")
						if v ~= "" and api.datatypes.hostname(v) and not ss[v] then ss[v] = true; suffix[#suffix + 1] = v end
					end
				end
			end
			if saw_geosite and cache_basename then
				local compiled_f = api.CACHE_PATH .. "/user_rules/" .. cache_basename
				if fs.access(compiled_f) then
					for line in (fs.readfile(compiled_f) or ""):gmatch("[^\r\n]+") do
						local v = api.trim(line):lower()
						if v ~= "" and api.datatypes.hostname(v) and not ss[v] then
							ss[v] = true
							suffix[#suffix + 1] = v
						end
					end
				end
			end
			return exact, suffix, keyword, regex
		end
		local function append_host_ip_route_rules(exact, suffix, keyword, regex, cidrs, target_out)
			local is_reject = (target_out == "block")
			if #exact > 0 or #suffix > 0 or #keyword > 0 or #regex > 0 then
				local dr = is_reject and { action = "reject" } or { action = "route", outbound = target_out }
				if #exact > 0 then dr.domain = exact end
				if #suffix > 0 then dr.domain_suffix = suffix end
				if #keyword > 0 then dr.domain_keyword = keyword end
				if #regex > 0 then dr.domain_regex = regex end
				table.insert(route.rules, dr)
			end
			if #cidrs > 0 then
				if is_reject then
					table.insert(route.rules, { ip_cidr = cidrs, action = "reject" })
				else
					table.insert(route.rules, { ip_cidr = cidrs, action = "route", outbound = target_out })
				end
			end
		end
		local function ensure_local_chnroute_ruleset()
			local c4 = "/usr/share/kwall/rules/chnroute"
			local c6 = "/usr/share/kwall/rules/chnroute6"
			local st4 = fs.stat(c4)
			if not st4 or (st4.size or 0) == 0 then return nil end
			local st6 = fs.stat(c6)
			local sig = string.format("%s:%s:%s:%s", tostring(st4.size or 0), tostring(st4.mtime or 0), tostring(st6 and st6.size or 0), tostring(st6 and st6.mtime or 0))
			fs.mkdirr(CACHE_PATH)
			local sig_f = CACHE_PATH .. "/kwl_chnroute_rs.sig"
			local srs_f = CACHE_PATH .. "/kwl_chnroute_rs.srs"
			local json_f = CACHE_PATH .. "/kwl_chnroute_rs.json"
			local old_sig = fs.access(sig_f) and api.trim(fs.readfile(sig_f) or "") or ""
			if old_sig == sig then
				if (fs.stat(srs_f, "size") or 0) > 0 then
					return { type = "local", tag = "kwl_chnroute_rs", format = "binary", path = srs_f }
				elseif (fs.stat(json_f, "size") or 0) > 0 then
					return { type = "local", tag = "kwl_chnroute_rs", format = "source", path = json_f }
				end
			end
			local cidrs = {}
			for _, fp in ipairs({ c4, c6 }) do
				if fs.access(fp) then
					for line in (fs.readfile(fp) or ""):gmatch("[^\r\n]+") do
						local s = api.trim(line:gsub("#.*$", ""))
						if s ~= "" and s:find("[0-9a-fA-F]") then
							cidrs[#cidrs + 1] = '"' .. s:gsub('["\\]', '') .. '"'
						end
					end
				end
			end
			if #cidrs == 0 then return nil end
			local json_tmp = json_f .. ".tmp." .. tostring(nixio and nixio.getpid and nixio.getpid() or math.random(10000, 99999))
			fs.writefile(json_tmp, '{"version":1,"rules":[{"ip_cidr":[' .. table.concat(cidrs, ",") .. ']}]}')
			os.rename(json_tmp, json_f)
			local sb_bin = api.finded_com("sing-box")
			if sb_bin and not NO_RUN then
				local srs_tmp = srs_f .. ".tmp." .. tostring(nixio and nixio.getpid and nixio.getpid() or math.random(10000, 99999))
				local rc = sys.call(string.format("%s rule-set compile %s -o %s >/dev/null 2>&1",
					api.util.shellquote(sb_bin), api.util.shellquote(json_f), api.util.shellquote(srs_tmp)))
				if rc == 0 and (fs.stat(srs_tmp, "size") or 0) > 0 then
					os.rename(srs_tmp, srs_f)
					pcall(api.remove, json_f)
					fs.writefile(sig_f, sig)
					return { type = "local", tag = "kwl_chnroute_rs", format = "binary", path = srs_f }
				end
				pcall(api.remove, srs_tmp)
			end
			fs.writefile(sig_f, sig)
			return { type = "local", tag = "kwl_chnroute_rs", format = "source", path = json_f }
		end

		if redir_port then
			table.insert(route.rules, {
				network = { "udp" },
				port = { 123 },
				action = "route",
				outbound = "direct",
			})
		end
		if need_core_chn_fallback then
			local ok_su_c, simple_util_c = pcall(require, "luci.kwall.util_simple_shunt")
			if ok_su_c and simple_util_c and simple_util_c.load_custom_rule_lists then
				local crl = simple_util_c.load_custom_rule_lists(false)
				local proxy_step_out = nil
				local function get_proxy_step()
					if not proxy_step_out then
						proxy_step_out = wrap_scene_step("kwl-step:scene:proxy_list", COMMON.default_outbound_tag)
					end
					return proxy_step_out
				end
				if use_block_list ~= "0" and crl.has_block then
					local be, bs, bk, br = split_dom_tokens(crl.block_domains, "block_host")
					append_host_ip_route_rules(be, bs, bk, br, crl.block_ips, "block")
				end
				if use_proxy_list ~= "0" and use_direct_list ~= "0" and crl.has_promoted_proxy then
					local ppe, pps, ppk, ppr = split_dom_tokens(crl.promoted_proxy_domains, nil)
					append_host_ip_route_rules(ppe, pps, ppk, ppr, {}, get_proxy_step())
				end
				if use_direct_list ~= "0" and crl.has_direct then
					local de, ds, dk, dr = split_dom_tokens(crl.direct_domains, "direct_host")
					append_host_ip_route_rules(de, ds, dk, dr, crl.direct_ips, wrap_scene_step("kwl-step:scene:direct_list", "direct"))
				end
				if use_proxy_list ~= "0" and (crl.has_user_proxy or crl.has_stock_proxy) then
					local p_doms, p_ips = {}, {}
					for _, x in ipairs(crl.user_proxy_domains) do p_doms[#p_doms + 1] = x end
					for _, x in ipairs(crl.stock_proxy_domains) do p_doms[#p_doms + 1] = x end
					for _, x in ipairs(crl.user_proxy_ips) do p_ips[#p_ips + 1] = x end
					for _, x in ipairs(crl.stock_proxy_ips) do p_ips[#p_ips + 1] = x end
					local pe, ps, pk, pr = split_dom_tokens(p_doms, "proxy_host")
					append_host_ip_route_rules(pe, ps, pk, pr, p_ips, get_proxy_step())
				end
			end
		end
		for index, value in ipairs(rules) do
			table.insert(route.rules, rules[index])
		end
		if need_core_chn_fallback and (not node or node.protocol ~= "_shunt") then
			local chn_out = wrap_scene_step("kwl-step:scene:chn_direct", "direct")
			local chn_dom_rule = {
				domain_suffix = { "cn", "xn--fiqs8s", "xn--fiqz9s" },
				action = "route",
				outbound = chn_out,
			}
			table.insert(route.rules, chn_dom_rule)
			for _, gcand in ipairs({ "/etc/" .. api.c_config .. "/rules_cache/geosite_cn.srs", "/usr/share/sing-box/geosite-cn.srs" }) do
				if (fs.stat(gcand, "size") or 0) > 0 then
					add_rule_set({ type = "local", tag = "kwl_geosite_cn_local", format = "binary", path = gcand })
					table.insert(route.rules, { rule_set = { "kwl_geosite_cn_local" }, action = "route", outbound = chn_out })
					break
				end
			end
			local chn_rs = ensure_local_chnroute_ruleset()
			if chn_rs then
				add_rule_set(chn_rs)
				table.insert(route.rules, { rule_set = { chn_rs.tag }, action = "route", outbound = chn_out })
			end
		end
		-- Traditional non-shunt mode universal BitTorrent / Tracker anti-ban direct protection
		if redir_port and (not node or node.protocol ~= "_shunt") and not api.is_returnhome_mode()
			and COMMON.default_outbound_tag and COMMON.default_outbound_tag ~= "direct" and COMMON.default_outbound_tag ~= "block" then
			local ok_su, simple_util = pcall(require, "luci.kwall.util_simple_shunt")
			table.insert(route.rules, {
				protocol = { "bittorrent" },
				action = "route",
				outbound = "direct",
			})
			if ok_su and simple_util and simple_util.PUBLIC_BT_TRACKER_SUFFIXES then
				table.insert(route.rules, {
					domain_suffix = simple_util.PUBLIC_BT_TRACKER_SUFFIXES,
					action = "route",
					outbound = "direct",
				})
			end
		end
	end

	if run_in_global and is_sb_extended and has_wireguard_tag and api.uci_get_c("@global[0]", "warp_clean_exit") == "1"
		and COMMON.default_outbound_tag and COMMON.default_outbound_tag ~= "direct" and COMMON.default_outbound_tag ~= "block"
		and not tostring(COMMON.default_outbound_tag):find("WARP", 1, true) and not tostring(COMMON.default_outbound_tag):find("^kwl%-warp%-exit") then
		local gwarp_tag = "kwl-warp-exit-global"
		table.insert(outbounds, {
			type = "warp",
			tag = gwarp_tag,
			mtu = 1280,
			detour = COMMON.default_outbound_tag,
			profile = { detour = COMMON.default_outbound_tag },
		})
		COMMON.default_outbound_tag = gwarp_tag
		if not NO_RUN then
			api.log("  - 已启用全局 Cloudflare WARP 洁净落地包装（隧道内免配置防送中）")
		end
	end
	if COMMON.default_outbound_tag then
		route.final = COMMON.default_outbound_tag
	end

	local use_optimistic_dns = (dns_listen_port ~= nil)
	local ipv6_tproxy_on = (api.uci_get_c("@global_forwarding[0]", "ipv6_tproxy") == "1")
	local default_dual_strategy = ipv6_tproxy_on and "prefer_ipv6" or "prefer_ipv4"
	local direct_strategy, default_outTag
	if dns_listen_port or direct_dns_listen_port then
		local remote_strategy, remote_server_domain_resolver, fakedns_tag, dns_detour_servers, use_realip_dns_in
		local disable_dns_cache = (not use_optimistic_dns) and ((dns_cache and dns_cache == "0") and true or false) or false
		local auto_dns_cache_cap = (not NO_RUN and not disable_dns_cache) and select(3, get_adaptive_mem_profile()) or nil
		dns = {
			servers = {},
			rules = {},
			timeout = "5s",
			disable_cache = disable_dns_cache,
			disable_expire = false, --禁用 DNS 缓存过期。
			cache_capacity = auto_dns_cache_cap,
			optimistic = (use_optimistic_dns and not disable_dns_cache) and true or nil,
			reverse_mapping = true, --在响应 DNS 查询后存储 IP 地址的反向映射以为路由目的提供域名。
		}

		default_outTag = COMMON.default_outbound_tag
		if not default_outTag or default_outTag == "direct" or default_outTag == "block" then
			if COMMON.ruleset_download_tag and COMMON.ruleset_download_tag ~= "direct" and COMMON.ruleset_download_tag ~= "block" then
				default_outTag = COMMON.ruleset_download_tag
			elseif outbounds then
				local first_node
				for _, v in ipairs(outbounds) do
					local is_grp = (v.type == "urltest" or v.type == "selector" or v.type == "fallback")
					local is_auto_ep = (v.type == "warp" or v.type == "masque" or v.realm ~= nil)
					if not tostring(v.tag or ""):find("^kwl%-step:") and (is_grp or (not v["_flag_proxy_tag"] and v["_id"] and (is_auto_ep or (v.server and (v.server_port or v.server_ports))))) then
						first_node = first_node or v.tag
						if is_grp then
							default_outTag = v.tag
							break
						end
					end
				end
				if not default_outTag or default_outTag == "direct" or default_outTag == "block" then
					default_outTag = first_node or default_outTag
				end
			end
		end
		local remote_server = {}
		local remote_template = nil

		if dns_listen_port then
			if dns_socks_address and dns_socks_port then
				default_outTag = "dns_socks_out"
				table.insert(outbounds, 1, {
					type = "socks",
					tag = default_outTag,
					server = dns_socks_address,
					server_port = tonumber(dns_socks_port)
				})
			end

			remote_strategy = default_dual_strategy
			if remote_dns_query_strategy == "UseIPv4" then
				remote_strategy = "ipv4_only"
			elseif remote_dns_query_strategy == "UseIPv6" then
				remote_strategy = "ipv6_only"
			end

			remote_server = {
				tag = "remote",
				domain_resolver = "direct",
				detour = default_outTag,
			}

			local function parse_dot_doq_spec(raw, fallback_port)
				local s = api.trim(tostring(raw or "")):gsub("^tls://", ""):gsub("^quic://", ""):gsub("/.*$", "")
				local main_part, bind_ip = s:match("^([^,]+),(.+)$")
				if not main_part then main_part = s end
				if bind_ip then bind_ip = api.trim(bind_ip):gsub("^%[", ""):gsub("%]$", "") end
				local host, port_str
				if main_part:sub(1, 1) == "[" then
					host, port_str = main_part:match("^%[([^%]]+)%][:#]?(%d*)$")
				else
					local colon_cnt = select(2, main_part:gsub(":", ""))
					if main_part:find("#") then
						host, port_str = main_part:match("^([^#]+)#(%d+)$")
					elseif colon_cnt == 1 then
						host, port_str = main_part:match("^([^:]+):(%d+)$")
					end
				end
				host = api.trim(host or main_part)
				local pnum = tonumber(port_str) or tonumber(fallback_port) or 853
				return host, pnum, (bind_ip and bind_ip ~= "" and bind_ip or nil)
			end

			local function bind_encrypted_dns_hostname(hostname, explicit_ip)
				if not hostname or hostname == "" or api.is_ip(hostname) or not api.datatypes.hostname(hostname) then
					return
				end
				local rip = explicit_ip or KNOWN_DOH_IPS[hostname:lower()]
				if rip then
					if not hosts_predefined then hosts_predefined = {} end
					hosts_predefined[hostname] = rip
					remote_server_domain_resolver = "hosts"
				elseif default_outTag and default_outTag ~= "direct" and default_outTag ~= "block" and not api.is_local_ip(hostname) then
					table.insert(dns.servers, {
						tag = "remote_bootstrap",
						type = "tcp",
						server = api.is_returnhome_mode() and "223.5.5.5" or "1.1.1.1",
						server_port = 53,
						detour = default_outTag,
					})
					remote_server_domain_resolver = "remote_bootstrap"
				else
					GLOBAL.DNS_HOSTNAME[hostname] = true
					remote_server_domain_resolver = "direct"
				end
			end

			if remote_dns_udp_server then
				if remote_dns_quic then
					local q_host, q_port, q_ip = parse_dot_doq_spec(remote_dns_udp_server, tonumber(remote_dns_udp_port) or 853)
					remote_server.type = "quic"
					remote_server.server = q_host
					remote_server.server_port = q_port
					bind_encrypted_dns_hostname(q_host, q_ip)
				else
					remote_server.type = "udp"
					remote_server.server = remote_dns_udp_server
					remote_server.server_port = tonumber(remote_dns_udp_port) or 53
				end
			elseif remote_dns_tcp_server then
				if remote_dns_tls then
					local t_host, t_port, t_ip = parse_dot_doq_spec(remote_dns_tcp_server, tonumber(remote_dns_tcp_port) or 853)
					remote_server.type = "tls"
					remote_server.server = t_host
					remote_server.server_port = t_port
					bind_encrypted_dns_hostname(t_host, t_ip)
				else
					remote_server.type = "tcp"
					remote_server.server = remote_dns_tcp_server
					remote_server.server_port = tonumber(remote_dns_tcp_port) or 53
				end
			elseif remote_dns_doh then
				local raw_rdoh = api.trim(tostring(remote_dns_doh))
				if has_sdns_tag and raw_rdoh:lower():find("^sdns://") then
					remote_server.type = "sdns"
					remote_server.stamp = raw_rdoh:match("^([^,%s]+)") or raw_rdoh
				else
				local _a = api.parseDoH(remote_dns_doh)
				if _a then
					remote_server.type = "https"
					if remote_dns_http3 then
						remote_server.type = "h3"
					end
					remote_server.server = _a.hostname
					remote_server.server_port = _a.port or 443
					remote_server.path = _a.pathname or ""

					if not api.is_ip(_a.hostname) and api.datatypes.hostname(_a.hostname) then
						local rip = _a.hostip or KNOWN_DOH_IPS[_a.hostname:lower()]
						if rip then
							if not hosts_predefined then hosts_predefined = {} end
							hosts_predefined[_a.hostname] = rip
							remote_server_domain_resolver = "hosts"
						elseif default_outTag and default_outTag ~= "direct" and default_outTag ~= "block" and not api.is_local_ip(_a.hostname) then
							table.insert(dns.servers, {
								tag = "remote_bootstrap",
								type = "tcp",
								server = api.is_returnhome_mode() and "223.5.5.5" or "1.1.1.1",
								server_port = 53,
								detour = default_outTag,
							})
							remote_server_domain_resolver = "remote_bootstrap"
						else
							GLOBAL.DNS_HOSTNAME[_a.hostname] = true
							remote_server_domain_resolver = "direct"
						end
					end
				end
				end
			elseif remote_dns_tls and remote_dns_tls ~= "1" then
				local t_host, t_port, t_ip = parse_dot_doq_spec(remote_dns_tls, tonumber(remote_dns_tcp_port) or 853)
				remote_server.type = "tls"
				remote_server.server = t_host
				remote_server.server_port = t_port
				bind_encrypted_dns_hostname(t_host, t_ip)
			elseif remote_dns_quic and remote_dns_quic ~= "1" then
				local q_host, q_port, q_ip = parse_dot_doq_spec(remote_dns_quic, tonumber(remote_dns_udp_port) or 853)
				remote_server.type = "quic"
				remote_server.server = q_host
				remote_server.server_port = q_port
				bind_encrypted_dns_hostname(q_host, q_ip)
			end

			if not remote_server.type or (remote_server.type ~= "sdns" and (not remote_server.server or remote_server.server == "")) then
				remote_server.type = "https"
				remote_server.server = api.is_returnhome_mode() and "223.5.5.5" or "1.1.1.1"
				remote_server.server_port = 443
				remote_server.path = "/dns-query"
			end

			if remote_server.server and api.is_local_ip(remote_server.server) then  --dns为本地ip，不走代理
				remote_server.detour = "direct"
			end

			if remote_server_domain_resolver then
				remote_server.domain_resolver = remote_server_domain_resolver
			end

			remote_template = api.clone(remote_server)
			if is_sb_extended and (remote_server.type == "https" or remote_server.type == "h3" or remote_server.type == "sdns")
				and remote_server.detour and remote_server.detour ~= "direct" and remote_server.detour ~= "block" then
				remote_server.tag = "remote_primary"
				table.insert(dns.servers, remote_server)
				local backup_ip
				if api.is_returnhome_mode() then
					backup_ip = (remote_server.server == "223.5.5.5") and "223.6.6.6" or "223.5.5.5"
				else
					local srv_l = tostring(remote_server.server or ""):lower()
					backup_ip = (srv_l:find("^8%.8%.") or srv_l:find("dns.google", 1, true)) and "1.1.1.1" or "8.8.8.8"
				end
				table.insert(dns.servers, {
					tag = "remote_backup",
					type = "https",
					server = backup_ip,
					server_port = 443,
					path = "/dns-query",
					detour = remote_server.detour,
				})
				table.insert(dns.servers, {
					tag = "remote",
					type = "fallback",
					servers = { "remote_primary", "remote_backup" },
					strategy = "sequential",
					timeout = "5s",
				})
			else
				table.insert(dns.servers, remote_server)
			end

			fakedns_tag = "remote_fakeip"
			use_realip_dns_in = ((remote_dns_fake or inner_fakedns == "1") and dns_listen_port and realip_dns_listen_port and tonumber(realip_dns_listen_port) ~= nil) and true or false
			if remote_dns_fake or inner_fakedns == "1" then
				table.insert(dns.servers, {
					tag = fakedns_tag,
					type = "fakeip",
					inet4_range = "198.18.0.0/16",
					inet6_range = "2001:2::/48",
				})

				if not experimental then
					experimental = {}
				end
				experimental.cache_file = {
					enabled = true,
					store_fakeip = true,
					path = api.CACHE_PATH .. "/singbox_" .. sanitize_cache_db_flag(flag, NO_RUN) .. ".db"
				}
			end
		end

		if direct_dns_udp_server or direct_dns_tcp_server or direct_dns_doh then
			if dns_listen_port then
				local domain = {}
				local nodes_domain_text = sys.exec(string.format([[uci show %s 2>/dev/null | sed -n "s/.*\.\(address\|download_address\)='\([^']*\)'/\2/p" | sort -u]], api.util.shellquote(api.c_config)))
				string.gsub(nodes_domain_text, '[^' .. "\r\n" .. ']+', function(w)
					w = (w or ""):lower()
					if not api.vps_domain_exclude(w) and api.datatypes.hostname(w) and not GLOBAL.VPS_EXCLUDE[w] then
						table.insert(domain, w)
					end
				end)
				if #domain > 0 then
					table.insert(dns_domain_rules, 1, {
						outboundTag = "direct",
						domain = domain
					})
				end
			end

			direct_strategy = default_dual_strategy
			if direct_dns_query_strategy == "UseIPv4" then
				direct_strategy = "ipv4_only"
			elseif direct_dns_query_strategy == "UseIPv6" then
				direct_strategy = "ipv6_only"
			end

			if direct_dns_doh then
				local raw_ddoh = api.trim(tostring(direct_dns_doh))
				if has_sdns_tag and raw_ddoh:lower():find("^sdns://") then
					table.insert(dns.servers, {
						tag = "direct",
						type = "sdns",
						stamp = raw_ddoh:match("^([^,%s]+)") or raw_ddoh,
						detour = "direct",
					})
				else
				local _d = api.parseDoH(direct_dns_doh)
				if _d then
					local has_direct_boot_srv = false
					local function ensure_direct_bootstrap_srv()
						if has_direct_boot_srv then return end
						local def_boot = api.is_returnhome_mode() and "1.1.1.1" or "223.5.5.5"
						local boot_raw = (bootstrap_dns_server and bootstrap_dns_server ~= "") and bootstrap_dns_server or def_boot
						local boot_addr, boot_port = boot_raw:match("^([^#]+)#(%d+)$")
						if not boot_addr then boot_addr, boot_port = boot_raw, "53" end
						if boot_addr:find("^127%.") or boot_addr == "::1" or boot_addr == "0.0.0.0" then boot_addr, boot_port = def_boot, "53" end
						table.insert(dns.servers, {
							tag = "direct_bootstrap",
							type = "udp",
							server = boot_addr,
							server_port = tonumber(boot_port) or 53,
							detour = "direct",
						})
						has_direct_boot_srv = true
					end

					local direct_srv = {
						tag = "direct",
						type = (direct_dns_http3 == "1") and "h3" or "https",
						server = _d.hostname,
						server_port = _d.port or 443,
						path = _d.pathname or "",
						detour = "direct",
					}
					if not api.is_ip(_d.hostname) and api.datatypes.hostname(_d.hostname) then
						local dip = _d.hostip or KNOWN_DOH_IPS[_d.hostname:lower()]
						if dip then
							if not hosts_predefined then hosts_predefined = {} end
							hosts_predefined[_d.hostname] = dip
							direct_srv.domain_resolver = "hosts"
						else
							ensure_direct_bootstrap_srv()
							direct_srv.domain_resolver = "direct_bootstrap"
						end
					end
					local ntp_doms = get_system_ntp_domains()
					if #ntp_doms > 0 then
						ensure_direct_bootstrap_srv()
						dns._ntp_bootstrap_domains = ntp_doms
					end
					table.insert(dns.servers, direct_srv)
				else
					table.insert(dns.servers, {
						tag = "direct",
						type = "local",
						prefer_go = true,
						neighbor_domain = { ".", ".lan" },
						detour = "direct",
					})
				end
				end
			else
				local direct_dns_server, port, type
				if direct_dns_udp_server then
					port = tonumber(direct_dns_port) or 53
					direct_dns_server = direct_dns_udp_server
					type = "udp"
				elseif direct_dns_tcp_server then
					port = tonumber(direct_dns_port) or 53
					direct_dns_server = direct_dns_tcp_server
					type = "tcp"
				end

				table.insert(dns.servers, {
					tag = "direct",
					type = type,
					server = direct_dns_server,
					server_port = port,
					detour = "direct",
				})
			end
		else
			table.insert(dns.servers, {
				tag = "direct",
				type = "local",
				prefer_go = true,
				neighbor_domain = { ".", ".lan" },
				detour = "direct",
			})
		end

		local default_dns_flag = dns_listen_port and "remote" or "direct"
		if dns_listen_port then
			if dns_socks_address and dns_socks_port then
			else
				if node_id and redir_port then
					local node = get_node_by_id(node_id)
				if node and node.protocol == "_shunt" then
					if COMMON.default_outbound_tag == "direct" then
						default_dns_flag = "direct"
					end
				end
				else default_dns_flag = "direct"
				end
			end
		end
		if not direct_dns_doh and dns_listen_port then
			for _, nd in ipairs(get_system_ntp_domains()) do
				GLOBAL.DNS_HOSTNAME[nd] = true
			end
		end
		dns.final = default_dns_flag
		dns.strategy = default_dual_strategy

		--按分流顺序DNS
		if dns_domain_rules and #dns_domain_rules > 0 then
			for index, value in ipairs(dns_domain_rules) do
				if value.outboundTag and (value.domain or value.domain_suffix or value.domain_keyword or value.domain_regex or value.rule_set) then
					local dns_rule = {
						action = "route",
						server = value.outboundTag,
						domain = (value.domain and #value.domain > 0) and value.domain or nil,
						domain_suffix = (value.domain_suffix and #value.domain_suffix > 0) and value.domain_suffix or nil,
						domain_keyword = (value.domain_keyword and #value.domain_keyword > 0) and value.domain_keyword or nil,
						domain_regex = (value.domain_regex and #value.domain_regex > 0) and value.domain_regex or nil,
						rule_set = (value.rule_set and #value.rule_set > 0) and value.rule_set or nil,  --适配srs
						disable_cache = false,
						invert = value.invert,
					}
					if value.outboundTag == "block" then
						dns_rule.action = "predefined"
						dns_rule.rcode = "NOERROR"
						dns_rule.server = nil
						dns_rule.disable_cache = nil
					end
					if value.outboundTag == "direct" then
						if direct_dns_doh and direct_dns_client_ip and direct_dns_client_ip ~= "" then
							dns_rule.client_subnet = direct_dns_client_ip
						end
						local block_rule
						if direct_strategy == "ipv4_only" then
							block_rule = api.clone(dns_rule)
							block_rule.query_type = { "AAAA" }
						elseif direct_strategy == "ipv6_only" then
							block_rule = api.clone(dns_rule)
							block_rule.query_type = { "A" }
						end
						if block_rule then
							block_rule.action = "predefined"
							block_rule.rcode = "NOERROR"
							block_rule.disable_cache = nil
							block_rule.server = nil
							block_rule.client_subnet = nil
							table.insert(dns.rules, block_rule)
						end
					end
					if value.outboundTag ~= "block" and value.outboundTag ~= "direct" then
						dns_rule.server = "remote"
						dns_rule.rewrite_ttl = tonumber(remote_rewrite_ttl)
						if true then
							local block_rule
							if remote_strategy == "ipv4_only" then
								block_rule = api.clone(dns_rule)
								block_rule.query_type = { "AAAA" }
							elseif remote_strategy == "ipv6_only" then
								block_rule = api.clone(dns_rule)
								block_rule.query_type = { "A" }
							end
							if block_rule then
								block_rule.action = "predefined"
								block_rule.rcode = "NOERROR"
								block_rule.disable_cache = nil
								block_rule.server = nil
								block_rule.rewrite_ttl = nil
								table.insert(dns.rules, block_rule)
							end
						end
						dns_rule.client_subnet = remote_dns_client_ip
						local r_tpl = remote_template or remote_server
						if value.outboundTag ~= default_outTag and (r_tpl.address or r_tpl.server or r_tpl.stamp) then
							dns_detour_servers = dns_detour_servers or {}
							local is_local = (r_tpl.address and api.is_local_ip(r_tpl.address)) or
									(r_tpl.server and api.is_local_ip(r_tpl.server))  --dns为本地ip，不走代理
							local detour_target = is_local and "direct" or value.outboundTag
							local srv_tag = dns_detour_servers[detour_target]
							if not srv_tag then
								local remote_dns_server = api.clone(r_tpl)
								srv_tag = (value.shunt_tag and value.shunt_tag ~= "") and value.shunt_tag or ("dns-detour-" .. tostring(index))
								remote_dns_server.tag = srv_tag
								remote_dns_server.detour = detour_target
								table.insert(dns.servers, remote_dns_server)
								dns_detour_servers[detour_target] = srv_tag
							end
							dns_rule.server = srv_tag
						end
						if value.fakedns then
							-- Prevent RFC 9460 HTTPS/SVCB ipv4hint/ipv6hint direct leaks & 200ms remote DoH stalls on FakeIP domains
							local fakedns_svcb_rule = api.clone(dns_rule)
							fakedns_svcb_rule.query_type = { "HTTPS", "SVCB" }
							fakedns_svcb_rule.action = "predefined"
							fakedns_svcb_rule.rcode = "NOERROR"
							if use_realip_dns_in then
								fakedns_svcb_rule.inbound = { "dns-in" }
							end
							fakedns_svcb_rule.server = nil
							fakedns_svcb_rule.rewrite_ttl = nil
							fakedns_svcb_rule.disable_cache = nil
							fakedns_svcb_rule.client_subnet = nil
							table.insert(dns.rules, fakedns_svcb_rule)

							local fakedns_dns_rule = api.clone(dns_rule)
							if remote_strategy == "ipv4_only" then
								fakedns_dns_rule.query_type = { "A" }
							elseif remote_strategy == "ipv6_only" then
								fakedns_dns_rule.query_type = { "AAAA" }
							else
								fakedns_dns_rule.query_type = { "A", "AAAA" }
							end
							fakedns_dns_rule.server = fakedns_tag
							if use_realip_dns_in then
								fakedns_dns_rule.inbound = { "dns-in" }
							end
							fakedns_dns_rule.rewrite_ttl = 1
							fakedns_dns_rule.disable_cache = true
							fakedns_dns_rule.client_subnet = nil
							table.insert(dns.rules, fakedns_dns_rule)
						end
					end
					table.insert(dns.rules, dns_rule)
				end
			end
		end
		if default_dns_flag == "remote" then
			local cn_eval_active = (is_sb_extended and COMMON.cn_dns_eval_rs_tag ~= nil and dns_listen_port ~= nil and not remote_dns_fake)
			if cn_eval_active then
				local eval_qtypes = { "A", "AAAA" }
				if direct_strategy == "ipv4_only" then
					eval_qtypes = { "A" }
				elseif direct_strategy == "ipv6_only" then
					eval_qtypes = { "AAAA" }
				end
				local eval_ecs = (direct_dns_doh and direct_dns_client_ip and direct_dns_client_ip ~= "") and direct_dns_client_ip or nil
				table.insert(dns.rules, {
					query_type = eval_qtypes,
					action = "evaluate",
					server = "direct",
					client_subnet = eval_ecs,
					timeout = "1500ms",
				})
				table.insert(dns.rules, {
					query_type = eval_qtypes,
					match_response = true,
					rule_set = { COMMON.cn_dns_eval_rs_tag },
					action = "respond",
					race = true,
				})
			end
			local block_rule
			local dns_rule_query_type = { "A", "AAAA" }
			if remote_strategy == "ipv4_only" then
				block_rule = {
					query_type = { "AAAA" },
					action = "predefined",
					rcode = "NOERROR"
				}
				dns_rule_query_type = { "A" }
			elseif remote_strategy == "ipv6_only" then
				block_rule = {
					query_type = { "A" },
					action = "predefined",
					rcode = "NOERROR"
				}
				dns_rule_query_type = { "AAAA" }
			end
			if block_rule then
				table.insert(dns.rules, block_rule)
			end
			if remote_dns_fake then
				-- Prevent RFC 9460 HTTPS/SVCB ipv4hint/ipv6hint direct leaks & 200ms remote DoH stalls on FakeIP domains
				table.insert(dns.rules, {
					action = "predefined",
					rcode = "NOERROR",
					inbound = use_realip_dns_in and { "dns-in" } or nil,
					query_type = { "HTTPS", "SVCB" },
				})
				-- When default is not direct and enable fakedns, default DNS use FakeDNS.
				local fakedns_dns_rule = {
					action = "route",
					inbound = use_realip_dns_in and { "dns-in" } or nil,
					query_type = dns_rule_query_type,
					server = fakedns_tag,
					disable_cache = true,
					rewrite_ttl = 1
				}
				table.insert(dns.rules, fakedns_dns_rule)
			end
			local remote_dns_rule = {
				action = "route",
				server = "remote",
				speculative = (cn_eval_active and not remote_dns_fake) and true or nil,
				disable_cache = (not use_optimistic_dns) and true or false,
				rewrite_ttl = tonumber(remote_rewrite_ttl)
			}
			table.insert(dns.rules, remote_dns_rule)
		elseif default_dns_flag == "direct" then
			if direct_strategy == "ipv4_only" then
				table.insert(dns.rules, {
					query_type = { "AAAA" },
					action = "predefined",
					rcode = "NOERROR",
				})
			elseif direct_strategy == "ipv6_only" then
				table.insert(dns.rules, {
					query_type = { "A" },
					action = "predefined",
					rcode = "NOERROR",
				})
			end
		end
		if dns_listen_port then
			local dns_in_inbound = {
				type = "direct",
				tag = "dns-in",
				listen = "127.0.0.1",
				listen_port = tonumber(dns_listen_port),
			}
			table.insert(inbounds, dns_in_inbound)
			table.insert(route.rules, {
				action = "sniff",
				inbound = dns_in_inbound.tag,
				timeout = "100ms"
			})
			table.insert(route.rules, 1, {
				action = "hijack-dns",
				inbound = dns_in_inbound.tag
			})
		end
		if use_realip_dns_in then
			local realip_dns_inbound = {
				type = "direct",
				tag = "realip-dns-in",
				listen = "::",
				listen_port = tonumber(realip_dns_listen_port),
			}
			table.insert(inbounds, realip_dns_inbound)
			table.insert(route.rules, {
				action = "sniff",
				inbound = realip_dns_inbound.tag,
				timeout = "100ms"
			})
			table.insert(route.rules, 1, {
				action = "hijack-dns",
				inbound = realip_dns_inbound.tag
			})
			table.insert(dns.servers, {
				tag = "local_lan_hosts",
				type = "local",
				detour = "direct",
			})
			table.insert(dns.rules, 1, {
				inbound = realip_dns_inbound.tag,
				domain_suffix = { ".lan", ".local", ".home.arpa", "localhost" },
				action = "route",
				server = "local_lan_hosts",
			})
		end
		if direct_dns_listen_port then
			local direct_dns_inbound = {
				type = "direct",
				tag = "direct-dns-in",
				listen = "127.0.0.1",
				listen_port = tonumber(direct_dns_listen_port),
			}
			table.insert(inbounds, direct_dns_inbound)
			table.insert(route.rules, {
				action = "sniff",
				inbound = direct_dns_inbound.tag,
				timeout = "100ms"
			})
			table.insert(route.rules, 1, {
				action = "hijack-dns",
				inbound = direct_dns_inbound.tag
			})
			table.insert(dns.rules, 1, {
				inbound = direct_dns_inbound.tag,
				action = "route",
				server = "direct",
			})
			if direct_strategy == "ipv4_only" then
				table.insert(dns.rules, 1, {
					inbound = direct_dns_inbound.tag,
					query_type = { "AAAA" },
					action = "predefined",
					rcode = "NOERROR",
				})
			elseif direct_strategy == "ipv6_only" then
				table.insert(dns.rules, 1, {
					inbound = direct_dns_inbound.tag,
					query_type = { "A" },
					action = "predefined",
					rcode = "NOERROR",
				})
			end
		end
	end

	if not dns then
		dns = {
			servers = {{
				type = "local",
				tag = "direct",
				prefer_go = true,
				neighbor_domain = { ".", ".lan" },
				detour = "direct",
			}}
		}
	end

	route.default_domain_resolver = {
		server = "direct",
		strategy = direct_strategy or default_dual_strategy
	}

	if is_sb_extended and (COMMON.need_neighbor or (run_in_global and not NO_RUN and experimental and experimental.clash_api ~= nil)) then
		route.find_neighbor = true
		route.dhcp_lease_files = discover_dhcp_lease_files()
	end

	if not dns.rules then dns.rules = {} end

	for i, v in pairs(GLOBAL.DNS_SERVER) do
		table.insert(dns.servers, v.server)
		table.insert(dns.rules, 1, {
			action = "route",
			server = v.server.tag,
			disable_cache = false,
			domain = v.domain,
		})
	end
	if dns._ntp_bootstrap_domains then
		table.insert(dns.rules, 1, {
			action = "route",
			domain = dns._ntp_bootstrap_domains,
			server = "direct_bootstrap",
		})
		dns._ntp_bootstrap_domains = nil
	end
	if next(GLOBAL.DNS_HOSTNAME) then
		local hostname = {}
		for line, _ in pairs(GLOBAL.DNS_HOSTNAME) do
			table.insert(hostname, line)
		end
		table.insert(dns.rules, 1, {
			action = "route",
			query_type = { "A", "AAAA" },
			domain = hostname,
			server = "direct"
		})
	end
	if dns and dns_listen_port then
		local ok_su, simple_util = pcall(require, "luci.kwall.util_simple_shunt")
		-- 1) Industrial FakeIP Filter + domains_excluded (+ direct_host when not already ordered in Simple Shunt takeover)
		if ok_su and simple_util and simple_util.collect_fakeip_filter_domains and (remote_dns_fake or inner_fakedns == "1") then
			local ncfg = node_id and get_node_by_id and get_node_by_id(node_id) or nil
			local skip_dh = (ncfg and ncfg.protocol == "_shunt" and (ncfg.simple_takeover or "1") ~= "0") and true or false
			local fif = simple_util.collect_fakeip_filter_domains(skip_dh)
			local fif_block_qtype = nil
			if direct_dns_query_strategy == "UseIPv4" then fif_block_qtype = { "AAAA" }
			elseif direct_dns_query_strategy == "UseIPv6" then fif_block_qtype = { "A" } end
			local fif_ecs = (direct_dns_doh and direct_dns_client_ip and direct_dns_client_ip ~= "") and direct_dns_client_ip or nil
			local function prepend_fif_rule(match_key, match_list)
				if not match_list or #match_list == 0 then return end
				table.insert(dns.rules, 1, {
					action = "route",
					server = "direct",
					client_subnet = fif_ecs,
					[match_key] = match_list,
				})
				if fif_block_qtype then
					table.insert(dns.rules, 1, {
						query_type = fif_block_qtype,
						action = "predefined",
						rcode = "NOERROR",
						[match_key] = match_list,
					})
				end
			end
			prepend_fif_rule("domain_regex", fif.regex)
			prepend_fif_rule("domain_keyword", fif.keyword)
			prepend_fif_rule("domain_suffix", fif.suffix)
			prepend_fif_rule("domain", fif.exact)
		end
		-- 2) Block commercial private HTTPDNS scheduling domains when DNS Redirect is enabled (below dns_overrides so explicit overrides still win)
		if ok_su and simple_util and simple_util.PRIVATE_HTTPDNS_DOMAINS
			and (api.uci_get_c("@global[0]", "dns_redirect") or "1") == "1"
			and not api.is_returnhome_mode() then
			table.insert(dns.rules, 1, {
				domain = simple_util.PRIVATE_HTTPDNS_DOMAINS,
				action = "predefined",
				rcode = "NXDOMAIN",
			})
		end
		table.insert(dns.rules, 1, {
			domain_suffix = { "use-application-dns.net", "_dns.resolver.arpa" },
			action = "predefined",
			rcode = "NXDOMAIN",
		})
	end

	if dns then
		add_ech_dns(dns, outbounds, "direct")
	end

	-- Browser Private-DoH DNS Signals: Mozilla Firefox official canary NXDOMAIN + RFC 9462 DDR SVCB/HTTPS auto-upgrade suppression
	if dns and type(dns.rules) == "table" and api.get_effective_browser_doh_domains then
		local bdoh_on, bdoh_domains = api.get_effective_browser_doh_domains()
		if bdoh_on then
			if type(bdoh_domains) == "table" and #bdoh_domains > 0 then
				table.insert(dns.rules, 1, {
					domain_suffix = bdoh_domains,
					query_type = { "SVCB", "HTTPS" },
					action = "predefined",
					rcode = "NOERROR",
				})
			end
			table.insert(dns.rules, 1, {
				domain = { "use-application-dns.net" },
				action = "predefined",
				rcode = "NXDOMAIN",
			})
		end
	end

	-- Apply user per-domain DNS Overrides (Unlock DNS / Split-DNS / Static Hosts / rcode://) ahead of FakeIP
	do
		local ok_su, simple_util = pcall(require, "luci.kwall.util_simple_shunt")
		local raw_ov = api.uci_get_c("@global[0]", "dns_overrides")
		if ok_su and simple_util and simple_util.parse_dns_overrides and raw_ov and raw_ov ~= "" then
			local ov = simple_util.parse_dns_overrides(raw_ov)
			if ov and ov.active_count > 0 then
				for hn, hips in pairs(ov.hosts_exact or {}) do
					if not hosts_predefined then hosts_predefined = {} end
					hosts_predefined[hn] = hips
				end
				-- Insert in reverse so line 1 in user config stays highest priority at top of dns.rules
				for idx = #ov.entries, 1, -1 do
					local e = ov.entries[idx]
					if e.kind == "rcode" then
						local r_rule = {
							action = "predefined",
							rcode = e.rcode,
						}
						if #e.exact > 0 then r_rule.domain = e.exact end
						if #e.suffix > 0 then r_rule.domain_suffix = e.suffix end
						table.insert(dns.rules, 1, r_rule)
					elseif e.kind == "hosts_suffix" then
						-- Predefined wildcard DNS answers ("*.") so Answer RR owner matches exact queried subdomain, split by query_type with NODATA fallback
						local ans4, ans6 = {}, {}
						for _, ip in ipairs(e.ips) do
							if api.datatypes.ip4addr(ip) then
								ans4[#ans4 + 1] = string.format("*. 60 IN A %s", ip)
							elseif api.datatypes.ip6addr(ip) then
								ans6[#ans6 + 1] = string.format("*. 60 IN AAAA %s", ip)
							end
						end
						if #ans4 > 0 or #ans6 > 0 then
							local nodata_rule = {
								action = "predefined",
								rcode = "NOERROR",
							}
							if #e.exact > 0 then nodata_rule.domain = api.clone(e.exact) end
							if #e.suffix > 0 then nodata_rule.domain_suffix = api.clone(e.suffix) end
							table.insert(dns.rules, 1, nodata_rule)
							if #ans6 > 0 then
								local r6 = {
									query_type = { "AAAA" },
									action = "predefined",
									rcode = "NOERROR",
									answer = ans6,
								}
								if #e.exact > 0 then r6.domain = api.clone(e.exact) end
								if #e.suffix > 0 then r6.domain_suffix = api.clone(e.suffix) end
								table.insert(dns.rules, 1, r6)
							end
							if #ans4 > 0 then
								local r4 = {
									query_type = { "A" },
									action = "predefined",
									rcode = "NOERROR",
									answer = ans4,
								}
								if #e.exact > 0 then r4.domain = api.clone(e.exact) end
								if #e.suffix > 0 then r4.domain_suffix = api.clone(e.suffix) end
								table.insert(dns.rules, 1, r4)
							end
						end
					elseif e.kind == "hosts" and #e.exact > 0 then
						table.insert(dns.rules, 1, {
							domain = e.exact,
							action = "route",
							server = "hosts",
						})
					elseif e.kind == "cname" and (#e.exact > 0 or #e.suffix > 0) then
						local cn_srv = "direct"
						if e.system_only then
							cn_srv = "local_system_dns"
							local has_sys_dns = false
							for _, ds in ipairs(dns.servers or {}) do
								if ds.tag == cn_srv then has_sys_dns = true; break end
							end
							if not has_sys_dns then
								table.insert(dns.servers, {
									tag = cn_srv,
									type = "local",
									detour = "direct",
								})
							end
						end
						local cn_rule = {
							action = "route",
							server = cn_srv,
						}
						if #e.exact > 0 then cn_rule.domain = e.exact end
						if #e.suffix > 0 then cn_rule.domain_suffix = e.suffix end
						table.insert(dns.rules, 1, cn_rule)
					elseif e.kind == "server" then
						local ov_tag = "dns-ov-" .. tostring(idx)
						local detour_tag = "direct"
						local eff_proxy_out = default_outTag or COMMON.default_outbound_tag
						if e.via == "proxy" and eff_proxy_out and eff_proxy_out ~= "direct" and eff_proxy_out ~= "block" then
							detour_tag = eff_proxy_out
						end
						local srv
						if e.proto == "sdns" and has_sdns_tag then
							srv = {
								tag = ov_tag,
								type = "sdns",
								stamp = e.stamp,
								detour = detour_tag,
							}
						else
							srv = {
								tag = ov_tag,
								type = e.proto,
								server = e.host,
								server_port = e.port,
								detour = detour_tag,
							}
							if e.proto == "https" or e.proto == "h3" then
								srv.path = e.path or "/dns-query"
							end
							if e.host and not api.is_ip(e.host) then
								srv.domain_resolver = "direct"
							end
						end
						table.insert(dns.servers, srv)
						local r_rule = {
							action = "route",
							server = ov_tag,
						}
						if #e.exact > 0 then r_rule.domain = e.exact end
						if #e.suffix > 0 then r_rule.domain_suffix = e.suffix end
						table.insert(dns.rules, 1, r_rule)
					end
				end
			end
		end
	end

	table.insert(dns.servers, {
		tag = "hosts",
		type = "hosts",
		predefined = (hosts_predefined and next(hosts_predefined) ~= nil) and hosts_predefined or nil
	})
	table.insert(dns.rules, 1, {
		preferred_by = "hosts",
		action = "route",
		server = "hosts"
	})

	if COMMON.default_outbound_tag == "block" then
		route.final = nil
		table.insert(route.rules, {
			action = "reject"
		})
	end

	if next(rule_set_table) then
		route.rule_set = {}
		for k, v in pairs(rule_set_table) do
			table.insert(route.rule_set, v)
		end
	end

	local has_warp_ob, has_masque_ob, has_proxy_group_or_node = false, false, false
	for _, ob in ipairs(outbounds or {}) do
		if ob.type == "warp" then has_warp_ob = true end
		if ob.type == "masque" and is_sb_extended then has_masque_ob = true end
		if ob.type ~= "direct" and ob.type ~= "block" and ob.type ~= "dns" then
			has_proxy_group_or_node = true
		end
	end

	local has_fakeip_srv = false
	local dns_srv_cnt = 0
	if dns and type(dns.servers) == "table" then
		dns_srv_cnt = #dns.servers
		for _, ds in ipairs(dns.servers) do
			if type(ds) == "table" and (ds.type == "fakeip" or ds.inet4_range ~= nil or ds.inet6_range ~= nil) then
				has_fakeip_srv = true
				break
			end
		end
		if dns.fakeip and dns.fakeip.enabled then
			has_fakeip_srv = true
		end
		if not NO_RUN and not dns.disable_cache and dns_srv_cnt > 1 then
			dns.independent_cache = true
		end
	end

	local enable_dns_persist = (not NO_RUN) and (dns ~= nil) and (not dns.disable_cache)
	local enable_fip_persist = (not NO_RUN) and has_fakeip_srv
	if COMMON.has_remote_rs or enable_dns_persist or enable_fip_persist or has_warp_ob or has_masque_ob then
		if not experimental then experimental = {} end
		if not experimental.cache_file then
			experimental.cache_file = {
				enabled = true,
				path = api.CACHE_PATH .. "/singbox_" .. sanitize_cache_db_flag(flag, NO_RUN) .. ".db"
			}
		end
		if has_warp_ob then experimental.cache_file.store_warp_config = true end
		if has_masque_ob then experimental.cache_file.store_masque_config = true end
		if enable_fip_persist then
			experimental.cache_file.store_fakeip = true
		end
		if enable_dns_persist then
			experimental.cache_file.store_rdrc = true
			if use_optimistic_dns then
				experimental.cache_file.store_dns = true
			end
		end
		if enable_fip_persist or enable_dns_persist then
			local mode_tag = has_fakeip_srv and "fip" or "rip"
			local cid_raw = tostring(node_id or "") .. "_" .. tostring(COMMON.default_outbound_tag or "direct") .. "_" .. mode_tag
			experimental.cache_file.cache_id = cid_raw:gsub("[^%w_%-]", "_"):sub(1, 64)
		end
	end

	if is_sb_extended and (has_proxy_group_or_node or (experimental and experimental.clash_api)) then
		if not experimental then experimental = {} end
		experimental.unified_delay = { enabled = true }
	end

	local services = nil
	if not NO_RUN and (redir_port or dns_listen_port) then
		local _, auto_mem_limit, _, _, auto_oom_limit = get_adaptive_mem_profile()
		if auto_mem_limit then
			if not experimental then experimental = {} end
			experimental.debug = {
				memory_limit = auto_mem_limit
			}
		end
		if is_sb_extended and auto_oom_limit then
			services = {
				{
					type = "oom-killer",
					tag = "oom-killer",
					memory_limit = auto_oom_limit,
				}
			}
		end
	end

	local http_clients
	if outbounds then
		local force_direct_rs = (COMMON.ruleset_download_tag == "direct") or api.is_returnhome_mode()
		local proxy_tag = force_direct_rs and "direct" or (COMMON.ruleset_download_tag or COMMON.default_outbound_tag)
		if not force_direct_rs and (not proxy_tag or proxy_tag == "block" or proxy_tag == "direct") then  -- 如默认节点是特殊节点，则选一个可用节点作为出口(urltest优先)
			local first_node
			for _, v in ipairs(outbounds) do
				local is_grp = (v.type == "urltest" or v.type == "selector" or v.type == "fallback")
				local is_auto_ep = (v.type == "warp" or v.type == "masque" or v.realm ~= nil)
				if is_grp or (not v["_flag_proxy_tag"] and v["_id"] and (is_auto_ep or (v.server and (v.server_port or v.server_ports)))) then
					first_node = first_node or v.tag
					if is_grp then
						proxy_tag = v.tag
						break
					end
				end
			end
			if not proxy_tag or proxy_tag == "block" or proxy_tag == "direct" then
				proxy_tag = first_node
			end
		end
		local has_proxy_outbound = (not force_direct_rs) and (proxy_tag ~= nil and proxy_tag ~= "" and proxy_tag ~= "direct" and proxy_tag ~= "block")
		if not has_proxy_outbound then
			proxy_tag = "direct"
		end
		if route.rule_set then
			local is_rh_direct = api.is_returnhome_mode()
			local simple_util = (not has_proxy_outbound and not is_rh_direct) and require("luci.kwall.util_simple_shunt") or nil
			for _, rs in ipairs(route.rule_set) do
				if rs.type == "remote" then
					if not has_proxy_outbound and not is_rh_direct and rs.url and simple_util then
						rs.url = simple_util.rewrite_direct_ruleset_url(rs.url)
					end
					rs.http_client = has_proxy_outbound and "remote_http_client" or "direct_http_client"
				end
			end
			route.rule_set = consolidate_multitag_rulesets(route.rule_set)
		end
		http_clients = {
			{
				tag = "remote_http_client",
				detour = proxy_tag
			},
			{
				tag = "direct_http_client",
				detour = "direct"
			}
		}
		route.default_http_client = has_proxy_outbound and "remote_http_client" or "direct_http_client"
	end

	-- r53 Top 5: Surfboard `udp-policy-not-supported-behaviour` (DIRECT | REJECT) for UDP-incapable active outbound
	if route and type(route.rules) == "table" and node_id then
		local udp_behav = tostring(api.uci_get_c("@global_forwarding[0]", "udp_not_supported_behaviour") or "default"):lower()
		if udp_behav == "direct" or udp_behav == "reject" then
			local n_obj = api.uci_get_c(node_id)
			if n_obj and n_obj.protocol == "_shunt" then
				local ok_su_u, su_u = pcall(require, "luci.kwall.util_simple_shunt")
				local eff_id = (ok_su_u and su_u and su_u.get_effective_default_node) and su_u.get_effective_default_node(n_obj) or n_obj.default_node
				n_obj = (eff_id and eff_id ~= "" and not eff_id:find("^_")) and api.uci_get_c(eff_id) or nil
			end
			if n_obj and api.is_node_udp_unsupported and api.is_node_udp_unsupported(n_obj) then
				-- Exempt port 53 (DNS) and private/multicast UDP (224.0.0.0/4, ff00::/8) ahead of fallback rule
				table.insert(route.rules, {
					network = "udp",
					port = 53,
					action = "route",
					outbound = "direct",
				})
				table.insert(route.rules, {
					network = "udp",
					ip_cidr = { "224.0.0.0/4", "255.255.255.255/32", "ff00::/8" },
					action = "route",
					outbound = "direct",
				})
				table.insert(route.rules, {
					network = "udp",
					ip_is_private = true,
					action = "route",
					outbound = "direct",
				})
				if udp_behav == "reject" then
					table.insert(route.rules, {
						network = "udp",
						action = "reject",
					})
				else
					table.insert(route.rules, {
						network = "udp",
						action = "route",
						outbound = "direct",
					})
				end
			end
		end
	end

	if inbounds or outbounds then
		local _trace_st = (not NO_RUN and api.read_trace_session) and api.read_trace_session() or nil
		local _trace_on = (_trace_st and _trace_st.active == true)
		local config = {
			log = {
				disabled = (not _trace_on) and (log_enabled == "0" and true or false) or false,
				level = _trace_on and "debug" or get_log_level(loglevel),
				timestamp = true,
				output = logfile,
			},
			-- DNS
			dns = dns,
			-- 传入连接
			inbounds = inbounds,
			-- 传出连接
			outbounds = outbounds,
			-- 路由
			route = route,
			-- 实验性
			experimental = experimental,
			-- 守护服务
			services = services,
			-- HTTP Client
			http_clients = http_clients,
		}
		table.insert(outbounds, {
			type = "direct",
			tag = "direct",
			routing_mark = 255,
		})
		for index, value in ipairs(config.outbounds) do
			if not value["_flag_proxy_tag"] and not value.detour and value["_id"] and value.server and (value.server_port or value.server_ports) and not NO_RUN then
				sys.call(string.format("printf '%%s\n' %s >> %s", api.util.shellquote(tostring(value["_id"])), api.util.shellquote(api.TMP_PATH .. "/direct_node_list")))
			end
			if not value.detour and not value.bind_interface and (value.server or value.type == "masque" or value.type == "warp") then
				value.detour = "direct"
			end
			if value.type == "masque" and is_sb_extended and value.detour and value.detour ~= "direct" then
				value.profile = value.profile or {}
				if not value.profile.detour then value.profile.detour = value.detour end
			end
			if type(value.transport) == "table" and value.transport.type == "xhttp" and type(value.transport.download) == "table" then
				if not value.transport.download.detour and not value.bind_interface then
					value.transport.download.detour = value.detour or "direct"
				end
			end
			if value.server and not api.datatypes.hostname(value.server) and not value.realm
				and value.domain_resolver and value.domain_resolver.server ~= ECH_DNS_TAG then
				value.domain_resolver = nil
			end
			for k, v in pairs(config.outbounds[index]) do
				if k:find("_") == 1 then
					config.outbounds[index][k] = nil
				end
			end
		end
		local endpoints = extract_endpoints(config.outbounds, {})
		if #endpoints > 0 then
			config.endpoints = endpoints
		end
		if (run_in_global or flag == "global" or tostring(flag or ""):find("^acl_"))
			and os.getenv("KWALL_SKIP_JSON_OVERRIDE") ~= "1"
			and api.uci_get_c("@global_singbox[0]", "custom_override_enable") == "1" then
			local raw_patch = api.trim(tostring(api.uci_get_c("@global_singbox[0]", "custom_override_json") or ""))
			local ov_mode = api.trim(tostring(api.uci_get_c("@global_singbox[0]", "custom_override_mode") or "override"))
			if raw_patch ~= "" and raw_patch:sub(1, 1) == "{" then
				config = apply_protected_singbox_override(config, raw_patch, ov_mode)
			end
		end
		return api.json_stringify(config, 1)
	end
end

local TUN_BENCHMARK_CANDIDATES = {
	{ cidr = "198.19.250.1/30", net_u32 = 3323197952, mask_u32 = 4294967292 }, -- 198.19.250.0/30
	{ cidr = "198.19.249.1/30", net_u32 = 3323197696, mask_u32 = 4294967292 }, -- 198.19.249.0/30
	{ cidr = "198.19.248.1/30", net_u32 = 3323197440, mask_u32 = 4294967292 }, -- 198.19.248.0/30
	{ cidr = "198.19.247.1/30", net_u32 = 3323197184, mask_u32 = 4294967292 }, -- 198.19.247.0/30
}

local function le_hex_to_host_u32(hex8)
	if type(hex8) ~= "string" or #hex8 ~= 8 then return nil end
	local b1 = tonumber(hex8:sub(7, 8), 16)
	local b2 = tonumber(hex8:sub(5, 6), 16)
	local b3 = tonumber(hex8:sub(3, 4), 16)
	local b4 = tonumber(hex8:sub(1, 2), 16)
	if not (b1 and b2 and b3 and b4) then return nil end
	return ((b1 * 256 + b2) * 256 + b3) * 256 + b4
end

local function u32_band_eq(a, b, mask)
	-- Pure Lua 5.1 bitwise mask equality via prefix shift (mask is contiguous CIDR mask)
	if not mask or mask <= 0 then return false end
	local block = 4294967296 - mask
	if block <= 0 then return a == b end
	return math.floor(a / block) == math.floor(b / block)
end

function select_conflict_free_tun_addrs(want_ipv6, mock_proc_route)
	local raw_rt = mock_proc_route
	if raw_rt == nil then
		raw_rt = api.fs.access("/proc/net/route") and (api.fs.readfile("/proc/net/route") or "") or ""
	end
	local routes = {}
	for line in tostring(raw_rt or ""):gmatch("[^\r\n]+") do
		local iface, dest_hex, _, flags_hex, _, _, _, mask_hex =
			line:match("^(%S+)%s+(%x%x%x%x%x%x%x%x)%s+(%x+)%s+(%x+)%s+(%S+)%s+(%S+)%s+(%S+)%s+(%x%x%x%x%x%x%x%x)")
		if iface and iface ~= "kwl-tun" and dest_hex and mask_hex then
			local fl = tonumber(flags_hex, 16) or 0
			local du = le_hex_to_host_u32(dest_hex)
			local mu = le_hex_to_host_u32(mask_hex)
			-- RTF_UP == 1, ignore 0.0.0.0/0 default route (mu == 0)
			if (fl % 2 == 1) and du and mu and mu > 0 then
				routes[#routes + 1] = { dest = du, mask = mu }
			end
		end
	end
	local chosen = TUN_BENCHMARK_CANDIDATES[1].cidr
	if #routes > 0 then
		for _, cand in ipairs(TUN_BENCHMARK_CANDIDATES) do
			local conflict = false
			for _, rt in ipairs(routes) do
				local common_mask = math.min(rt.mask, cand.mask_u32)
				if u32_band_eq(rt.dest, cand.net_u32, common_mask) then
					conflict = true
					break
				end
			end
			if not conflict then
				chosen = cand.cidr
				break
			end
		end
	end
	if want_ipv6 then
		return { chosen, "fdfe:dcba:9876::1/126" }
	end
	return { chosen }
end

apply_singbox_override_for_probe = apply_protected_singbox_override

function gen_proto_config(var)
	var = var or {}
	if not assert_singbox_version(var["no_run"]) then
		return nil
	end
	local local_socks_address = var["local_socks_address"] or "0.0.0.0"
	local local_socks_port = var["local_socks_port"]
	local local_socks_mixed = var["local_socks_mixed"]
	local local_socks_username = var["local_socks_username"]
	local local_socks_password = var["local_socks_password"]
	local local_http_address = var["local_http_address"] or "0.0.0.0"
	local local_http_port = var["local_http_port"]
	local local_http_username = var["local_http_username"]
	local local_http_password = var["local_http_password"]
	local server_proto = var["server_proto"] or "socks"
	local server_address = var["server_address"]
	local server_port = var["server_port"]
	local server_username = var["server_username"]
	local server_password = var["server_password"]
	local local_redir_port = var["local_redir_port"]
	local tcp_proxy_way = var["tcp_proxy_way"] or "redirect"
	local log_file = var["log_file"] or "/dev/null"
	local loglevel = var["loglevel"] or "warn"

	local inbounds = {}
	local outbounds = {}
	local route_rules = {}

	if local_socks_port and tonumber(local_socks_port) then
		local inbound = {
			type = (local_socks_mixed == "1") and "mixed" or "socks",
			tag = "socks-in",
			listen = local_socks_address,
			listen_port = tonumber(local_socks_port),
		}
		if local_socks_username and local_socks_password and local_socks_username ~= "" and local_socks_password ~= "" then
			inbound.users = {
				{ username = local_socks_username, password = local_socks_password }
			}
		end
		table.insert(inbounds, inbound)
	end

	if local_http_port and tonumber(local_http_port) then
		local inbound = {
			type = "http",
			tag = "http-in",
			listen = local_http_address,
			listen_port = tonumber(local_http_port),
		}
		if local_http_username and local_http_password and local_http_username ~= "" and local_http_password ~= "" then
			inbound.users = {
				{ username = local_http_username, password = local_http_password }
			}
		end
		table.insert(inbounds, inbound)
	end

	if local_redir_port and tonumber(local_redir_port) then
		local auto_udp_nat_max = get_adaptive_mem_profile()
		local inbound_tproxy = {
			type = "tproxy",
			tag = "tproxy",
			listen = "::",
			listen_port = tonumber(local_redir_port),
			udp_nat_max = auto_udp_nat_max,
		}
		if tcp_proxy_way ~= "tproxy" then
			local inbound_redir = {
				type = "redirect",
				tag = "redirect_tcp",
				listen = "::",
				listen_port = tonumber(local_redir_port),
			}
			table.insert(inbounds, inbound_redir)
			table.insert(route_rules, build_inbound_sniff_rule(inbound_redir.tag, false))
			inbound_tproxy.tag = "tproxy_udp"
			inbound_tproxy.network = "udp"
		end
		table.insert(inbounds, inbound_tproxy)
		table.insert(route_rules, build_inbound_sniff_rule(inbound_tproxy.tag, inbound_tproxy.network == "udp"))
	end

	if server_proto and server_address and server_port and tonumber(server_port) then
		local outbound = {
			type = server_proto,
			tag = "out",
			server = server_address,
			server_port = tonumber(server_port),
			detour = "direct",
		}
		if server_proto == "socks" then
			outbound.version = "5"
		end
		if server_username and server_password and server_username ~= "" and server_password ~= "" then
			outbound.username = server_username
			outbound.password = server_password
		end
		if not api.is_ip(server_address) and api.datatypes.hostname(server_address) then
			outbound.domain_resolver = { server = "direct" }
		end
		table.insert(outbounds, outbound)
	end

	table.insert(outbounds, {
		type = "direct",
		tag = "direct",
		routing_mark = 255,
	})

	local config = {
		log = {
			disabled = (log_file == "/dev/null"),
			level = get_log_level(loglevel),
			timestamp = true,
			output = (log_file ~= "/dev/null") and log_file or nil,
		},
		dns = {
			servers = {
				{
					type = "local",
					tag = "direct",
					prefer_go = true,
					neighbor_domain = { ".", ".lan" },
					detour = "direct",
				}
			},
			final = "direct",
		},
		inbounds = inbounds,
		outbounds = outbounds,
		route = {
			rules = (#route_rules > 0) and route_rules or nil,
			final = (#outbounds > 1) and "out" or "direct",
			default_domain_resolver = { server = "direct" },
		},
	}
	return api.json_stringify(config, 1)
end

_G.gen_config = gen_config
_G.gen_proto_config = gen_proto_config

if type(arg) == "table" and type(arg[0]) == "string" and arg[0]:find("util_sing%-box%.lua$") and arg[1] then
	local func = _G[arg[1]]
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
