-- Copyright (C) 2026 Openwrt-Passwall Organization
-- Copyright (C) 2026 kiddin9
-- Simple Shunt (简洁分流) core helper for Sing-Box and DNS/Firewall helpers

module("luci.kwall.util_simple_shunt", package.seeall)
local api = require "luci.kwall.api"
local datatypes = api.datatypes

OFFICIAL_RULESET_BASE = "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo"
MIRROR_RULESET_BASE = "https://cdn.jsdelivr.net/gh/MetaCubeX/meta-rules-dat@sing/geo"
DEFAULT_RULESET_BASE = "auto"
DEFAULT_FALLBACK_GH_PROXY = "https://gh-proxy.org/"
DEFAULT_HEALTH_URL = "https://www.gstatic.com/generate_204"
DEFAULT_HEALTH_INTERVAL = "3m"
DEFAULT_FAILBACK_TOLERANCE = 30000
DEFAULT_DYNAMIC_POOL_TOLERANCE = 80
DEFAULT_UPDATE_INTERVAL = "1d"
AI_STICKY_PROBE_URL = "https://chat.openai.com/cdn-cgi/trace"

COMMON_NTP_DOMAINS = {
	"ntp.aliyun.com", "ntp1.aliyun.com", "ntp.tencent.com", "time1.cloud.tencent.com",
	"ntp.ntsc.ac.cn", "cn.ntp.org.cn", "cn.pool.ntp.org", "0.openwrt.pool.ntp.org",
	"1.openwrt.pool.ntp.org", "2.openwrt.pool.ntp.org", "3.openwrt.pool.ntp.org",
	"time.apple.com", "time.asia.apple.com", "time.windows.com", "time.cloudflare.com",
}

PRIVATE_HTTPDNS_DOMAINS = {
	"httpdns.alicdn.com", "httpdns-api.aliyuncs.com", "httpdns-sc.aliyuncs.com",
	"httpdns.volcengineapi.com", "httpdns.baidu.com", "httpdns.baidubce.com",
	"httpsdns.baidu.com", "httpdns.bilivideo.com", "httpdns.c.cdnhwc2.com",
	"httpdns.music.163.com", "httpdns.n.netease.com", "music.httpdns.c.163.com",
	"lofter.httpdns.c.163.com", "httpdns.push.oppomobile.com", "httpdns.meituan.com",
	"httpdns.jd.com", "dns.weixin.qq.com.cn", "aedns.weixin.qq.com",
}

PUBLIC_BT_TRACKER_SUFFIXES = {
	"opentrackr.org", "openbittorrent.com", "stealth.si", "torrent.eu.org",
	"exodus.desync.com", "explodie.org", "tracker.cyberia.is", "tracker.moeking.me",
	"tracker.tiny-vps.com", "tracker.dler.org", "tracker.bt4g.com", "bttrack.9you.com",
}

DEFAULT_FAKEIP_FILTER_EXACT = {
	"localhost", "wpad", "isatap", "router.asus.com",
	"msftconnecttest.com", "www.msftconnecttest.com", "msftncsi.com", "www.msftncsi.com",
	"dns.msftncsi.com", "ipv6.msftconnecttest.com",
	"captive.apple.com", "gsp1.apple.com", "mesu.apple.com", "time-ios.apple.com",
	"connectivitycheck.gstatic.com", "connectivitycheck.android.com",
	"connectivitycheck.platform.hicloud.com", "connect.rom.miui.com",
	"detectportal.firefox.com", "nmcheck.gnome.org", "network-test.debian.org",
	"localhost.ptlogin2.qq.com", "localhost.sec.qq.com", "localhost.work.weixin.qq.com",
	"stun.l.google.com", "stun1.l.google.com", "stun2.l.google.com", "stun.qq.com",
}

DEFAULT_FAKEIP_FILTER_SUFFIX = {
	"lan", "local", "localdomain", "localhost", "home.arpa", "in-addr.arpa", "ip6.arpa",
	"invalid", "example", "test", "ts.net", "tailscale.com", "zerotier.com",
	"pool.ntp.org", "ntp.org.cn", "ntp.aliyun.com", "ntp.tencent.com",
	"srv.nintendo.net", "n.n.srv.nintendo.net", "playstation.net",
	"xboxlive.com", "battlenet.com.cn", "cmbchina.com", "95555.com.cn",
	"icbc.com.cn", "ccb.com", "abchina.com", "boc.cn", "bankcomm.com",
	"mcdn.bilivideo.cn", "cm.bilibili.com",
}

local function canon_domain_rule_token(raw_line)
	local s = api.trim(tostring(raw_line or ""):gsub("#.*$", ""))
	if s == "" then return "" end
	if s:find("^regexp:") then
		local r = api.trim(s:sub(8))
		return (r ~= "") and ("regexp:" .. r) or ""
	end
	s = api.sanitize_domain_entry(s):lower()
	if s == "" or s:sub(1, 1) == "#" then return "" end
	if s:find("^domain:") then
		s = api.trim(s:sub(8)):gsub("^%.+", "")
	end
	return s
end

local function canon_ip_rule_token(raw_line)
	local s = api.trim(tostring(raw_line or ""):gsub("#.*$", ""))
	if s == "" or s:lower():find("^geoip[/:]") then return nil, nil end
	local ip, mask = s:match("^([^/]+)/(%d+)$")
	if ip and mask then
		local m = tonumber(mask)
		if datatypes.ip4addr(ip) and m and m >= 0 and m <= 32 then
			local key = (m == 32) and ip:lower() or (ip:lower() .. "/" .. tostring(m))
			return s, key
		elseif datatypes.ip6addr(ip) and m and m >= 0 and m <= 128 then
			local key = (m == 128) and ip:lower() or (ip:lower() .. "/" .. tostring(m))
			return s, key
		end
		return nil, nil
	elseif datatypes.ip4addr(s) then
		return s .. "/32", s:lower()
	elseif datatypes.ip6addr(s) then
		return s .. "/128", s:lower()
	end
	return nil, nil
end

-- In-program built-in custom rule baseline (kept separate from /etc/kwall/rules/* edit boxes so edit boxes hold ONLY user custom entries)
BUILTIN_CUSTOM_RULES = {
	direct_host = {
		{
			group = "KWall Probes, NTP & Domestic Rule Feeds",
			items = {
				"connect.rom.miui.com", "connectivitycheck.platform.hicloud.com", "ipw.cn", "ispip.clang.cn",
				"speedtest.cn", "ntp.ntsc.ac.cn", "cn.ntp.org.cn", "ntp.aliyun.com",
				"ntp.tencent.com",
			},
		},
		{
			group = "Apple & Microsoft Captive / Domestic Update CDNs",
			items = {
				"captive.apple.com", "mesu.apple.com", "swcdn.apple.com", "swdist.apple.com",
				"windowsupdate.microsoft.com", "windowsupdate.com", "delivery.mp.microsoft.com",
			},
		},
		{
			group = "Domestic Live & Game Download CDNs",
			items = {
				"douyucdn.cn", "douyucdn2.cn", "steamcontent.com", "steamchina.com",
				"steamserver.net", "xboxlive.cn", "dl.steam.clngaa.com", "dl.steam.ksyna.com",
				"st.dl.bscstorage.net", "st.dl.eccdnx.com", "st.dl.pinyuncloud.com", "cdn.mileweb.cs.steampowered.com.8686c.com",
				"epicgames-download1-1251447533.file.myqcloud.com",
			},
		},
		{
			group = "Domestic DoH / DoT & GitHub Mirrors",
			items = {
				"dns.alidns.com", "doh.pub", "dot.pub", "doh.360.cn",
				"dot.360.cn", "gh-proxy.org", "gh-proxy.com", "ghfast.top",
			},
		},
	},
	direct_ip = {
		{
			group = "Domestic Public DNS & NTP Servers",
			items = {
				"223.5.5.5", "223.6.6.6", "119.29.29.29", "119.28.28.28",
				"1.12.12.12", "120.53.53.53", "114.114.114.114", "114.114.115.115",
				"180.184.1.1", "180.184.2.2", "180.76.76.76", "101.226.4.6",
				"218.30.118.6", "203.107.6.88", "2400:3200::1", "2400:3200:baba::1",
				"2402:4e00::",
			},
		},
	},
	proxy_host = {
		{
			group = "KWall Program Probes, Exit-IP & Overseas DoH",
			items = {
				"ip-api.com", "ipwho.is", "ipinfo.io", "ip.sb",
				"ipapi.co", "ifconfig.me", "ifconfig.co", "icanhazip.com",
				"ident.me", "ping0.cc", "ip.skk.moe", "dnsleaktest.com",
				"dnsleak.com", "ipleak.net", "browserleaks.com", "browserleaks.org",
				"whoer.net", "whrq.net", "cloudflare-dns.com", "one.one.one.one",
				"dns.google", "quad9.net", "adguard-dns.com", "opendns.com",
				"cloudflareclient.com", "cp.cloudflare.com", "cp4.cloudflare.com", "challenges.cloudflare.com",
				"apple-relay.apple.com", "apple-relay.cloudflare.com", "apple-relay.fastly-edge.com",
			},
		},
		{
			group = "GitHub, Rule-Set CDNs & Package Registries",
			items = {
				"github.com", "githubusercontent.com", "githubassets.com", "github.io",
				"jsdelivr.net", "ghcr.io", "docker.io", "docker.com",
				"dockerstatic.com", "quay.io", "k8s.io", "gcr.io",
			},
		},
		{
			group = "Google, GMS & Search Services",
			items = {
				"google.com", "google.com.hk", "google.com.tw", "googleapis.com",
				"googleapis.cn", "googleusercontent.com", "gstatic.com", "1e100.net",
				"gvt1.com", "gvt2.com", "xn--ngstr-lra8j.com", "bing.com",
				"gemini.google", "notebooklm.google", "deepmind.google", "labs.google",
				"ai.google.dev",
			},
		},
		{
			group = "AI & Developer Platforms",
			items = {
				"openai.com", "chatgpt.com", "sora.com", "oaistatic.com",
				"oaiusercontent.com", "featuregates.org", "statsigapi.net", "anthropic.com",
				"claude.ai", "claudeusercontent.com", "grok.com", "x.ai",
				"perplexity.ai", "pplx.ai", "poe.com", "groq.com",
				"mistral.ai", "cohere.com", "fireworks.ai", "cursor.com",
				"cursor.sh", "windsurf.com", "codeium.com", "githubcopilot.com",
				"copilot.microsoft.com", "v0.dev", "bolt.new", "openrouter.ai",
				"together.ai", "replicate.com", "huggingface.co", "hf.co",
				"civitai.com", "midjourney.com",
			},
		},
		{
			group = "Overseas Streaming & Messaging CDNs",
			items = {
				"nflxvideo.net", "nflxso.net", "nflxext.com", "nflximg.net",
				"disneyplus.com", "bamgrid.com", "dssott.com", "scdn.co",
				"spotifycdn.com", "byteoversea.com", "ibytedtos.com", "ibyteimg.com",
				"muscdn.com", "tiktokcdn.com", "tiktokv.com", "telegram.org",
				"t.me", "tdesktop.com", "telegra.ph", "cdn-telegram.org",
				"telegram-cdn.org", "stel.com", "discord.com", "discordapp.com",
				"discordapp.net", "discord.gg", "discord.media",
			},
		},
	},
	proxy_ip = {
		{
			group = "Telegram Official MTProto DC Subnets",
			items = {
				"149.154.160.0/20", "95.161.64.0/20", "91.108.0.0/22", "91.108.4.0/22",
				"91.108.8.0/22", "91.108.12.0/22", "91.108.16.0/22", "91.108.20.0/22",
				"91.108.56.0/22", "91.105.192.0/23", "185.76.151.0/24", "109.239.140.0/24",
				"67.198.55.0/24", "2001:67c:4e8::/48", "2001:b28:f23c::/47", "2001:b28:f23f::/48",
				"2001:b28:f242::/48", "2a0a:f280::/32",
			},
		},
		{
			group = "Overseas Public DNS / DoH Bootstrap IPs",
			items = {
				"1.1.1.1", "1.0.0.1", "1.1.1.2", "1.0.0.2",
				"8.8.8.8", "8.8.4.4", "9.9.9.9", "149.112.112.112",
				"208.67.222.222", "208.67.220.220", "146.112.41.2", "94.140.14.14",
				"94.140.15.15", "94.140.14.140", "94.140.14.141", "2606:4700:4700::1111",
				"2606:4700:4700::1001", "2606:4700:4700::1112", "2606:4700:4700::1002", "2001:4860:4860::8888",
				"2001:4860:4860::8844", "2620:fe::fe", "2620:fe::9",
			},
		},
	},
}

local LEGACY_STOCK_COMMENTS = {
	["# Apple & Microsoft Captive / Domestic Update CDNs (avoid root domain direct override)"] = true,
	["# Apple & Microsoft Captive / Domestic Update CDNs"] = true,
	["# KWall Probes, NTP & Domestic Rule Feeds"] = true,
	["# Domestic Live & Media CDNs"] = true,
	["# Domestic Live & Game Download CDNs"] = true,
	["# Steam & Epic Domestic Download CDNs"] = true,
	["# Domestic DoT / DoH"] = true,
	["# Domestic DoH / DoT & GitHub Mirrors"] = true,
	["# Domestic Public DNS & NTP Servers"] = true,
	["# GitHub Mirrors"] = true,
	["# KWall Program Probes, Exit-IP & Overseas DoH"] = true,
	["# Core Relay, Package & Container Registries"] = true,
	["# GitHub, Rule-Set CDNs & Package Registries"] = true,
	["# Google & .google Services"] = true,
	["# Google, GMS & Search Services"] = true,
	["# AI & Developer Services (Region-Restricted / Static Assets Missing from GFWList)"] = true,
	["# AI & Developer Platforms"] = true,
	["# Streaming & Social Media CDNs"] = true,
	["# Overseas Streaming & Messaging CDNs"] = true,
	["# DNS & IP Leak Test"] = true,
	["# Telegram Official IPv4 & IPv6 DC Ranges (Pure-IP MTProto)"] = true,
	["# Telegram Official MTProto DC Subnets"] = true,
	["# Overseas Public DNS / DoH Bootstrap IPs"] = true,
}

local LEGACY_RETIRED_TOKENS = {
	direct_host = {
		["download.delivery.mp.microsoft.com"] = true,
	},
	proxy_host = {
		["engage.cloudflareclient.com"] = true,
		["registry-1.docker.io"] = true,
		["registry.k8s.io"] = true,
	},
	proxy_ip = {
		["2606:4700:4700::1101"] = true,
	},
}

local LEGACY_TEMPLATE_MIN_MATCH = {
	direct_host = 18,
	direct_ip = 7,
	proxy_host = 40,
	proxy_ip = 22,
}

local function get_builtin_rule_list_and_set(basename, is_ip)
	local list, set = {}, {}
	for _, grp in ipairs(BUILTIN_CUSTOM_RULES[basename] or {}) do
		for _, raw in ipairs(grp.items or {}) do
			if is_ip then
				local cidr, key = canon_ip_rule_token(raw)
				if cidr and key and not set[key] then
					set[key] = true
					list[#list + 1] = cidr
				end
			else
				local tok = canon_domain_rule_token(raw)
				if tok ~= "" and not set[tok] then
					set[tok] = true
					list[#list + 1] = tok
				end
			end
		end
	end
	return list, set
end

function strip_builtin_custom_rule_lines(basename, raw_text)
	if not raw_text or raw_text == "" then return "" end
	local is_ip = (basename:sub(-3) == "_ip")
	local blist, bset = get_builtin_rule_list_and_set(basename, is_ip)
	if #blist == 0 then return raw_text end
	local retired = LEGACY_RETIRED_TOKENS[basename] or {}

	local has_legacy_hdr = false
	local matched_stock = {}
	local matched_cnt = 0
	local lines = {}
	for line in tostring(raw_text):gsub("\r\n", "\n"):gmatch("[^\n]+") do
		lines[#lines + 1] = line
		local trimmed = api.trim(line)
		if trimmed ~= "" then
			if trimmed:sub(1, 1) == "#" then
				if LEGACY_STOCK_COMMENTS[trimmed] then has_legacy_hdr = true end
			elseif is_ip then
				local _, key = canon_ip_rule_token(trimmed)
				if key and (bset[key] or retired[key]) and not matched_stock[key] then
					matched_stock[key] = true
					matched_cnt = matched_cnt + 1
				end
			else
				local tok = canon_domain_rule_token(trimmed)
				if tok ~= "" and (bset[tok] or retired[tok]) and not matched_stock[tok] then
					matched_stock[tok] = true
					matched_cnt = matched_cnt + 1
				end
			end
		end
	end
	local threshold = LEGACY_TEMPLATE_MIN_MATCH[basename] or math.max(5, math.floor(#blist * 0.8))
	if not has_legacy_hdr and matched_cnt < threshold then
		return raw_text
	end

	local kept = {}
	for _, line in ipairs(lines) do
		local trimmed = api.trim(line)
		if trimmed ~= "" then
			if trimmed:sub(1, 1) == "#" then
				if not LEGACY_STOCK_COMMENTS[trimmed] then
					kept[#kept + 1] = line
				end
			elseif is_ip then
				local _, key = canon_ip_rule_token(trimmed)
				if not (key and (bset[key] or retired[key])) then
					kept[#kept + 1] = line
				end
			else
				local tok = canon_domain_rule_token(trimmed)
				if not (tok ~= "" and (bset[tok] or retired[tok])) then
					kept[#kept + 1] = line
				end
			end
		end
	end
	if #kept == 0 then return "" end
	return table.concat(kept, "\n") .. "\n"
end

function ensure_user_rule_files_migrated(force)
	local udir = string.format("/etc/%s/rules", api.c_config)
	local marker = udir .. "/.builtin_migrated"
	if not force and api.fs.access(marker) then
		return false
	end
	api.fs.mkdirr(udir)
	for _, fn in ipairs({ "direct_host", "direct_ip", "proxy_host", "proxy_ip", "block_host", "block_ip" }) do
		local fp = udir .. "/" .. fn
		if api.fs.access(fp) then
			local orig = api.fs.readfile(fp) or ""
			local cleaned = strip_builtin_custom_rule_lines(fn, orig)
			if cleaned ~= orig then
				api.fs.writefile(fp, cleaned)
			end
		else
			api.fs.writefile(fp, "")
		end
	end
	api.fs.writefile(marker, "1\n")
	return true
end

local function extract_plain_host_from_tok(tok)
	if not tok or tok == "" then return nil, false end
	if tok:find("^geosite:") or tok:find("^keyword:") or tok:find("^regexp:") or tok:find("^rule%-set:") or tok:find("^rs:") then
		return nil, false
	end
	if tok:find("^full:") then
		local h = api.trim(tok:sub(6))
		return (h ~= "" and h or nil), true
	end
	return tok, false
end

local function is_strict_child_of_suffix_set(host, suffix_set)
	if not host or host == "" or not suffix_set then return nil end
	local dot = host:find(".", 1, true)
	while dot do
		local parent = host:sub(dot + 1)
		if parent ~= "" and suffix_set[parent] then
			return parent
		end
		dot = host:find(".", dot + 1, true)
	end
	return nil
end

function is_global_unconstrained_shunt_rule(r)
	if not r or r.enabled == "0" then return false end
	if tostring(r.invert or "0") == "1" then return false end
	if #to_array(r.sources) > 0 then return false end
	if api.trim(tostring(r.port or "")) ~= "" then return false end
	if #to_array(r.protocol) > 0 then return false end
	local inb = to_array(r.inbound)
	if #inb > 0 then
		local has_tp = false
		for _, ib in ipairs(inb) do
			if ib == "tproxy" then has_tp = true; break end
		end
		if not has_tp then return false end
	end
	local tgt = api.trim(tostring(r.node or "_default"))
	if tgt == "" then return false end
	return true
end

function collect_single_node_shunt_customs()
	local out = {
		block_domains = {},
		block_ips = {},
		direct_domains = {},
		direct_ips = {},
		proxy_domains = {},
		proxy_ips = {},
	}
	local claimed_dom = {}
	local claimed_ip = {}
	api.uci_foreach_c("simple_shunt_rule", function(r)
		if not is_global_unconstrained_shunt_rule(r) then return end
		local tgt = api.trim(tostring(r.node or "_default"))
		local dom_bucket, ip_bucket
		if tgt == "_blackhole" then
			dom_bucket, ip_bucket = out.block_domains, out.block_ips
		elseif tgt == "_direct" then
			dom_bucket, ip_bucket = out.direct_domains, out.direct_ips
		else
			dom_bucket, ip_bucket = out.proxy_domains, out.proxy_ips
		end
		for _, raw in ipairs(to_array(r.domains)) do
			local tok = canon_domain_rule_token(raw)
			if tok ~= "" and not tok:find("^rule%-set:") and not tok:find("^rs:") and not claimed_dom[tok] then
				claimed_dom[tok] = true
				dom_bucket[#dom_bucket + 1] = tok
			end
		end
		for _, raw in ipairs(to_array(r.ip_cidrs)) do
			local cidr, key = canon_ip_rule_token(raw)
			if cidr and key and not claimed_ip[key] then
				claimed_ip[key] = true
				ip_bucket[#ip_bucket + 1] = { cidr = cidr, key = key }
			end
		end
	end)
	return out
end

function load_custom_rule_lists(is_returnhome)
	if is_returnhome == nil then
		is_returnhome = api.is_returnhome_mode()
	end
	ensure_user_rule_files_migrated(false)
	local udir = string.format("/etc/%s/rules", api.c_config)
	local builtin_dh = get_builtin_rule_list_and_set("direct_host", false)
	local builtin_di = get_builtin_rule_list_and_set("direct_ip", true)
	local builtin_ph = get_builtin_rule_list_and_set("proxy_host", false)
	local builtin_pi = get_builtin_rule_list_and_set("proxy_ip", true)

	local function read_user_dom_list(fn)
		local list, seen, suffix_set = {}, {}, {}
		local fp = udir .. "/" .. fn
		if api.fs.access(fp) then
			for line in (api.fs.readfile(fp) or ""):gmatch("[^\r\n]+") do
				local tok = canon_domain_rule_token(line)
				if tok ~= "" and not seen[tok] then
					seen[tok] = true
					list[#list + 1] = tok
					local h, is_full = extract_plain_host_from_tok(tok)
					if h and not is_full then
						suffix_set[h] = true
					end
				end
			end
		end
		return list, seen, suffix_set
	end

	local function read_user_ip_list(fn)
		local list, seen = {}, {}
		local fp = udir .. "/" .. fn
		if api.fs.access(fp) then
			for line in (api.fs.readfile(fp) or ""):gmatch("[^\r\n]+") do
				local cidr, key = canon_ip_rule_token(line)
				if cidr and key and not seen[key] then
					seen[key] = true
					list[#list + 1] = cidr
				end
			end
		end
		return list, seen
	end

	-- 1) User Block (highest priority; in Single-Node mode also aggregate custom domains/ip_cidrs from all global simple_shunt_rule sections)
	local g_nid = api.uci_get_c("@global[0]", "node") or ""
	local g_is_shunt = (g_nid ~= "" and api.uci_get_c(g_nid, "protocol") == "_shunt")
	local all_shunt_custom = collect_single_node_shunt_customs()
	local sn_custom = (not g_is_shunt) and all_shunt_custom or nil
	local shunt_blk_dom_seen, shunt_blk_sfx, shunt_blk_ip_seen = {}, {}, {}
	local shunt_prx_dom_seen, shunt_prx_ip_seen = {}, {}
	if g_is_shunt and all_shunt_custom then
		for _, tok in ipairs(all_shunt_custom.block_domains or {}) do
			shunt_blk_dom_seen[tok] = true
			local h, is_full = extract_plain_host_from_tok(tok)
			if h and not is_full then shunt_blk_sfx[h] = true end
		end
		for _, it in ipairs(all_shunt_custom.block_ips or {}) do shunt_blk_ip_seen[it.key] = true end
		for _, tok in ipairs(all_shunt_custom.proxy_domains or {}) do shunt_prx_dom_seen[tok] = true end
		for _, it in ipairs(all_shunt_custom.proxy_ips or {}) do shunt_prx_ip_seen[it.key] = true end
	end
	local function append_dom_tokens(src, list, seen, suffix_set)
		if not src then return end
		for _, tok in ipairs(src) do
			if tok ~= "" and not seen[tok] then
				seen[tok] = true
				list[#list + 1] = tok
				if suffix_set then
					local h, is_full = extract_plain_host_from_tok(tok)
					if h and not is_full then suffix_set[h] = true end
				end
			end
		end
	end
	local function append_ip_tokens(src, list, seen)
		if not src then return end
		for _, item in ipairs(src) do
			if not seen[item.key] then
				seen[item.key] = true
				list[#list + 1] = item.cidr
			end
		end
	end

	local block_doms, block_dom_seen, block_sfx = read_user_dom_list("block_host")
	append_dom_tokens(sn_custom and sn_custom.block_domains, block_doms, block_dom_seen, block_sfx)
	local block_ips, block_ip_seen = read_user_ip_list("block_ip")
	append_ip_tokens(sn_custom and sn_custom.block_ips, block_ips, block_ip_seen)

	local function is_dom_blocked(tok, h)
		return block_dom_seen[tok] or (h and (block_sfx[h] or is_strict_child_of_suffix_set(h, block_sfx) ~= nil)) or false
	end

	-- 2) User Direct & User Proxy raw read
	local raw_u_direct_doms, raw_u_direct_seen = read_user_dom_list("direct_host")
	append_dom_tokens(sn_custom and sn_custom.direct_domains, raw_u_direct_doms, raw_u_direct_seen, nil)
	local raw_u_direct_ips, raw_u_direct_ip_seen = read_user_ip_list("direct_ip")
	append_ip_tokens(sn_custom and sn_custom.direct_ips, raw_u_direct_ips, raw_u_direct_ip_seen)
	local raw_u_proxy_doms, raw_u_proxy_seen = read_user_dom_list("proxy_host")
	append_dom_tokens(sn_custom and sn_custom.proxy_domains, raw_u_proxy_doms, raw_u_proxy_seen, nil)
	local raw_u_proxy_ips, raw_u_proxy_ip_seen = read_user_ip_list("proxy_ip")
	append_ip_tokens(sn_custom and sn_custom.proxy_ips, raw_u_proxy_ips, raw_u_proxy_ip_seen)

	local direct_doms, direct_dom_seen, direct_sfx = {}, {}, {}
	local user_direct_dom_seen = {}
	for _, tok in ipairs(raw_u_direct_doms) do
		local h, is_full = extract_plain_host_from_tok(tok)
		if not is_dom_blocked(tok, h) then
			direct_dom_seen[tok] = true
			user_direct_dom_seen[tok] = true
			direct_doms[#direct_doms + 1] = tok
			if h and not is_full then direct_sfx[h] = true end
		end
	end

	local direct_ips, direct_ip_seen = {}, {}
	local user_direct_ip_seen = {}
	for _, cidr in ipairs(raw_u_direct_ips) do
		local _, key = canon_ip_rule_token(cidr)
		if key and not block_ip_seen[key] then
			direct_ip_seen[key] = true
			user_direct_ip_seen[key] = true
			direct_ips[#direct_ips + 1] = cidr
		end
	end

	-- 3) Built-in Direct Baseline (active outside Return-Home mode; yields to explicit User Proxy / User Block in both Single-Node & Simple Shunt)
	if not is_returnhome then
		for _, tok in ipairs(builtin_dh) do
			local h, is_full = extract_plain_host_from_tok(tok)
			local overridden_by_uproxy = raw_u_proxy_seen[tok] or (h and raw_u_proxy_seen["full:" .. h])
				or shunt_prx_dom_seen[tok] or (h and shunt_prx_dom_seen["full:" .. h])
			local overridden_by_ublk = is_dom_blocked(tok, h) or shunt_blk_dom_seen[tok]
				or (h and (shunt_blk_sfx[h] or is_strict_child_of_suffix_set(h, shunt_blk_sfx) ~= nil))
			if not overridden_by_ublk and not direct_dom_seen[tok] and not overridden_by_uproxy then
				direct_dom_seen[tok] = true
				direct_doms[#direct_doms + 1] = tok
				if h and not is_full then direct_sfx[h] = true end
			end
		end
		for _, cidr in ipairs(builtin_di) do
			local _, key = canon_ip_rule_token(cidr)
			if key and not block_ip_seen[key] and not shunt_blk_ip_seen[key] and not direct_ip_seen[key] and not raw_u_proxy_ip_seen[key] and not shunt_prx_ip_seen[key] then
				direct_ip_seen[key] = true
				direct_ips[#direct_ips + 1] = cidr
			end
		end
	end

	-- 4) User Proxy (pre-shunt; promotes strict child subdomains above Direct across both Single-Node & Simple Shunt)
	local promoted_proxy_doms, promoted_seen = {}, {}
	local user_proxy_doms, user_proxy_seen = {}, {}
	for _, tok in ipairs(raw_u_proxy_doms) do
		local h = extract_plain_host_from_tok(tok)
		if not is_dom_blocked(tok, h) and not user_direct_dom_seen[tok] and not direct_dom_seen[tok] then
			if h and is_strict_child_of_suffix_set(h, direct_sfx) then
				promoted_seen[tok] = true
				promoted_proxy_doms[#promoted_proxy_doms + 1] = tok
			else
				user_proxy_seen[tok] = true
				user_proxy_doms[#user_proxy_doms + 1] = tok
			end
		end
	end
	if g_is_shunt then
		local pin_dir = api.uci_get_c("spl_pin_direct")
		local pin_prx = api.uci_get_c("spl_pin_proxy")
		if pin_prx and pin_prx.enabled ~= "0" and (not pin_prx.node or pin_prx.node == "_default") then
			local pin_dir_sfx = {}
			for k in pairs(direct_sfx) do pin_dir_sfx[k] = true end
			if pin_dir and pin_dir.enabled ~= "0" then
				for _, raw in ipairs(to_array(pin_dir.domains)) do
					local dtok = canon_domain_rule_token(raw)
					local dh, is_dfull = extract_plain_host_from_tok(dtok)
					if dh and not is_dfull then pin_dir_sfx[dh] = true end
				end
			end
			for _, raw in ipairs(to_array(pin_prx.domains)) do
				local ptok = canon_domain_rule_token(raw)
				local ph = extract_plain_host_from_tok(ptok)
				if ptok ~= "" and ph and not promoted_seen[ptok] and not shunt_blk_dom_seen[ptok]
					and not (shunt_blk_sfx[ph] or is_strict_child_of_suffix_set(ph, shunt_blk_sfx) ~= nil)
					and is_strict_child_of_suffix_set(ph, pin_dir_sfx) then
					promoted_seen[ptok] = true
					promoted_proxy_doms[#promoted_proxy_doms + 1] = ptok
				end
			end
		end
	end

	local user_proxy_ips, user_proxy_ip_seen = {}, {}
	for _, cidr in ipairs(raw_u_proxy_ips) do
		local _, key = canon_ip_rule_token(cidr)
		if key and not block_ip_seen[key] and not user_direct_ip_seen[key] then
			user_proxy_ip_seen[key] = true
			user_proxy_ips[#user_proxy_ips + 1] = cidr
		end
	end

	-- 5) Built-in Proxy Baseline (post-shunt fallback outside Return-Home mode; promotes specific subdomains such as apple-relay.apple.com if parent domain is in Direct)
	local stock_proxy_doms = {}
	local stock_proxy_ips = {}
	if not is_returnhome then
		for _, tok in ipairs(builtin_ph) do
			local h = extract_plain_host_from_tok(tok)
			if not is_dom_blocked(tok, h) and not direct_dom_seen[tok] and not promoted_seen[tok] and not user_proxy_seen[tok] then
				if h and is_strict_child_of_suffix_set(h, direct_sfx) then
					promoted_seen[tok] = true
					promoted_proxy_doms[#promoted_proxy_doms + 1] = tok
				else
					stock_proxy_doms[#stock_proxy_doms + 1] = tok
				end
			end
		end
		for _, cidr in ipairs(builtin_pi) do
			local _, key = canon_ip_rule_token(cidr)
			if key and not block_ip_seen[key] and not direct_ip_seen[key] and not user_proxy_ip_seen[key] then
				stock_proxy_ips[#stock_proxy_ips + 1] = cidr
			end
		end
	end

	return {
		block_domains = block_doms,
		block_ips = block_ips,
		has_block = (#block_doms > 0 or #block_ips > 0),
		promoted_proxy_domains = promoted_proxy_doms,
		has_promoted_proxy = (#promoted_proxy_doms > 0),
		direct_domains = direct_doms,
		direct_ips = direct_ips,
		has_direct = (#direct_doms > 0 or #direct_ips > 0),
		user_proxy_domains = user_proxy_doms,
		user_proxy_ips = user_proxy_ips,
		has_user_proxy = (#user_proxy_doms > 0 or #user_proxy_ips > 0),
		stock_proxy_domains = stock_proxy_doms,
		stock_proxy_ips = stock_proxy_ips,
		has_stock_proxy = (#stock_proxy_doms > 0 or #stock_proxy_ips > 0),
	}
end

function inspect_custom_rule_lists_ui()
	ensure_user_rule_files_migrated(false)
	local udir = string.format("/etc/%s/rules", api.c_config)
	local files = {
		{ name = "direct_host",      is_ip = false },
		{ name = "direct_ip",        is_ip = true  },
		{ name = "proxy_host",       is_ip = false },
		{ name = "proxy_ip",         is_ip = true  },
		{ name = "block_host",       is_ip = false },
		{ name = "block_ip",         is_ip = true  },
		{ name = "domains_excluded", is_ip = false },
	}
	local counts = {}
	local builtin_counts = {}
	local builtin_total = 0
	local user_total = 0
	local seen_by_file = {}

	local function canonical_user_set(fn, is_ip)
		local fp = udir .. "/" .. fn
		if not api.fs.access(fp) then return {}, 0 end
		local seen, cnt = {}, 0
		for line in (api.fs.readfile(fp) or ""):gmatch("[^\r\n]+") do
			if is_ip then
				local _, key = canon_ip_rule_token(line)
				if key and not seen[key] then
					seen[key] = true
					cnt = cnt + 1
				end
			else
				local tok = canon_domain_rule_token(line)
				if tok ~= "" and not seen[tok] then
					seen[tok] = true
					cnt = cnt + 1
				end
			end
		end
		return seen, cnt
	end

	local g_nid = api.uci_get_c("@global[0]", "node") or ""
	local g_is_shunt = (g_nid ~= "" and api.uci_get_c(g_nid, "protocol") == "_shunt")
	local sn_custom = (not g_is_shunt) and collect_single_node_shunt_customs() or nil
	local sn_map = sn_custom and {
		block_host  = sn_custom.block_domains,
		block_ip    = sn_custom.block_ips,
		direct_host = sn_custom.direct_domains,
		direct_ip   = sn_custom.direct_ips,
		proxy_host  = sn_custom.proxy_domains,
		proxy_ip    = sn_custom.proxy_ips,
	} or nil

	for _, f in ipairs(files) do
		local useen, ucnt = canonical_user_set(f.name, f.is_ip)
		if f.name == "domains_excluded" then
			if ucnt == 0 and not api.fs.access(udir .. "/domains_excluded") and api.fs.access("/usr/share/kwall/rules/domains_excluded") then
				for ln in (api.fs.readfile("/usr/share/kwall/rules/domains_excluded") or ""):gmatch("[^\r\n]+") do
					local tok = canon_domain_rule_token(ln)
					if tok ~= "" and not useen[tok] then
						useen[tok] = true
						ucnt = ucnt + 1
					end
				end
			end
			counts[f.name] = ucnt
			seen_by_file[f.name] = useen
		else
			if sn_map and sn_map[f.name] then
				for _, item in ipairs(sn_map[f.name]) do
					local k = f.is_ip and item.key or item
					if k and k ~= "" and not useen[k] then
						useen[k] = true
						ucnt = ucnt + 1
					end
				end
			end
			local blist = get_builtin_rule_list_and_set(f.name, f.is_ip)
			counts[f.name] = ucnt
			user_total = user_total + ucnt
			builtin_counts[f.name] = #blist
			builtin_total = builtin_total + #blist
			seen_by_file[f.name] = useen
		end
	end

	local dup_conflicts = {}
	local function check_dups(hi_fn, lo_fn)
		local hi, lo = seen_by_file[hi_fn] or {}, seen_by_file[lo_fn] or {}
		for k in pairs(lo) do
			if hi[k] then
				dup_conflicts[#dup_conflicts + 1] = { item = k, winner = hi_fn, shadowed = lo_fn }
			end
		end
	end
	check_dups("block_host", "direct_host")
	check_dups("block_host", "proxy_host")
	check_dups("direct_host", "proxy_host")
	check_dups("block_ip", "direct_ip")
	check_dups("block_ip", "proxy_ip")
	check_dups("direct_ip", "proxy_ip")
	table.sort(dup_conflicts, function(a, b) return a.item < b.item end)

	local is_rh = api.is_returnhome_mode()
	local crl = load_custom_rule_lists(is_rh)
	local total_active = #crl.block_domains + #crl.block_ips + #crl.promoted_proxy_domains
		+ #crl.direct_domains + #crl.direct_ips + #crl.user_proxy_domains + #crl.user_proxy_ips
		+ #crl.stock_proxy_domains + #crl.stock_proxy_ips

	return {
		counts = counts,
		user_total = user_total,
		builtin_counts = builtin_counts,
		builtin_total = builtin_total,
		builtin_active = (not is_rh),
		total_active = total_active,
		is_customized = (user_total > 0),
		dup_conflicts = dup_conflicts,
	}
end


FAKEIP_BYPASS_PRESET_DOMAINS = {
	game_console = {
		exact = { "stun.playstation.net", "lancache.steamcontent.com" },
		suffix = {
			"srv.nintendo.net", "n.nintendo.net", "stun.playstation.net",
			"xboxlive.com", "xbox.microsoft.com", "playfabapi.com",
			"stun.valve.net", "steamserver.net", "bnet.163.com",
		},
	},
	voice_webrtc = {
		exact = {
			"stun.l.google.com", "stun1.l.google.com", "stun2.l.google.com",
			"stun3.l.google.com", "stun4.l.google.com", "lens.l.google.com",
		},
		suffix = {
			"stun.twilio.com", "turn.twilio.com", "discord.media",
			"whatsapp.net", "stun.cloudflare.com",
		},
	},
	apple_push = {
		exact = { "time.apple.com", "time-ios.apple.com", "gs.apple.com" },
		suffix = {
			"push.apple.com", "mzstatic.com", "aaplimg.com", "ess.apple.com",
		},
	},
	cn_banking = {
		exact = { "kyfw.12306.cn" },
		suffix = {
			"icbc.com.cn", "ccb.com", "cmbchina.com", "abchina.com", "boc.cn",
			"bankcomm.com", "psbc.com", "95516.com", "unionpay.com",
			"alipay.com", "tenpay.com", "gov.cn",
		},
	},
}

function collect_fakeip_filter_domains(skip_direct_host)
	local exact, suffix, keyword, regex = {}, {}, {}, {}
	local seen_e, seen_s, seen_k, seen_r = {}, {}, {}, {}
	local function add_e(d)
		d = api.trim(tostring(d or "")):lower():gsub("^%.", "")
		if d ~= "" and not seen_e[d] then seen_e[d] = true; exact[#exact + 1] = d end
	end
	local function add_s(d)
		d = api.trim(tostring(d or "")):lower():gsub("^%*%.", ""):gsub("^%.", "")
		if d ~= "" and not seen_s[d] then seen_s[d] = true; suffix[#suffix + 1] = d end
	end
	local function add_k(d)
		d = api.trim(tostring(d or "")):lower()
		if d ~= "" and not seen_k[d] then seen_k[d] = true; keyword[#keyword + 1] = d end
	end
	local function add_r(d)
		d = api.trim(tostring(d or ""))
		if d ~= "" and not seen_r[d] then seen_r[d] = true; regex[#regex + 1] = d end
	end
	for _, d in ipairs(DEFAULT_FAKEIP_FILTER_EXACT) do add_e(d) end
	for _, d in ipairs(COMMON_NTP_DOMAINS) do add_e(d) end
	for _, d in ipairs(DEFAULT_FAKEIP_FILTER_SUFFIX) do add_s(d) end
	-- r53 Top 4: Merge user-selected Always-Real-IP scene presets purely in memory (zero modification to stock rule files)
	local raw_presets = api.uci_get_c("@global[0]", "fakeip_bypass_presets")
	local preset_list = type(raw_presets) == "table" and raw_presets or (type(raw_presets) == "string" and api.util.split(raw_presets, " ") or {})
	for _, pk in ipairs(preset_list) do
		local pdef = FAKEIP_BYPASS_PRESET_DOMAINS[api.trim(tostring(pk or ""))	:gsub(",", "")]
		if pdef then
			for _, ed in ipairs(pdef.exact or {}) do add_e(ed) end
			for _, sd in ipairs(pdef.suffix or {}) do add_s(sd) end
		end
	end

	local excl_path = string.format("/etc/%s/rules/domains_excluded", api.c_config)
	if api.fs.access(excl_path) then
		for line in (api.fs.readfile(excl_path) or ""):gmatch("[^\r\n]+") do
			local s = api.trim(line:gsub("#.*$", ""))
			if s ~= "" and not s:find("^geosite[/:]") then
				if s:find("^regexp:") then
					add_r(s:sub(8))
				elseif s:find("^full:") then
					add_e(s:sub(6))
				elseif s:find("^domain:") then
					add_s(s:sub(8))
				elseif s:find("^keyword:") then
					add_k(s:sub(9))
				elseif s:find("^%*%.") then
					add_s(s:sub(3))
				elseif api.datatypes.hostname(s) then
					add_s(s)
				end
			end
		end
	end

	local pin_dir_sec = api.uci_get_c("spl_pin_direct")
	if pin_dir_sec and pin_dir_sec.enabled ~= "0" then
		for _, raw in ipairs(to_array(pin_dir_sec.domains)) do
			local tok = canon_domain_rule_token(raw)
			if tok ~= "" and not tok:find("^geosite:") then
				if tok:find("^regexp:") then add_r(tok:sub(8))
				elseif tok:find("^full:") then add_e(tok:sub(6))
				elseif tok:find("^keyword:") then add_k(tok:sub(9))
				elseif api.datatypes.hostname(tok) then add_s(tok) end
			end
		end
	end

	if not skip_direct_host then
		local crl = load_custom_rule_lists(api.is_returnhome_mode())
		for _, tok in ipairs(crl.direct_domains) do
			if not tok:find("^geosite:") then
				if tok:find("^regexp:") then
					add_r(tok:sub(8))
				elseif tok:find("^full:") then
					add_e(tok:sub(6))
				elseif tok:find("^keyword:") then
					add_k(tok:sub(9))
				elseif api.datatypes.hostname(tok) then
					add_s(tok)
				end
			end
		end
	end

	return { exact = exact, suffix = suffix, keyword = keyword, regex = regex }
end

RULESET_URL_BASES = {
	{ key = "auto", label = "Auto (GitHub Raw when proxied, jsDelivr CDN when direct)" },
	{ key = "https://cdn.jsdelivr.net/gh/MetaCubeX/meta-rules-dat@sing/geo", label = "jsDelivr CDN" },
	{ key = "https://fastly.jsdelivr.net/gh/MetaCubeX/meta-rules-dat@sing/geo", label = "jsDelivr CDN (Fastly)" },
	{ key = "https://testingcf.jsdelivr.net/gh/MetaCubeX/meta-rules-dat@sing/geo", label = "jsDelivr CDN (Cloudflare)" },
	{ key = "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo", label = "GitHub Raw" },
}

-- Curated rule sets from MetaCubeX/meta-rules-dat@sing/geo (Sing-Box .srs)
CLASH_RULESET_CACHE_DIR = "/etc/kwall/rules_cache"
CLASH_RULESET_MANIFEST = "/etc/kwall/rules_cache/manifest.json"

function is_clash_text_ruleset_url(clean_lv)
	if not clean_lv or clean_lv == "" then return false end
	return (clean_lv:match("%.ya?ml$") ~= nil)
		or (clean_lv:match("%.list$") ~= nil)
		or (clean_lv:match("%.txt$") ~= nil)
		or (clean_lv:match("%.conf$") ~= nil)
		or (clean_lv:match("%.rule$") ~= nil)
end

function convert_clash_ruleset_to_singbox(raw_text)
	if type(raw_text) ~= "string" then
		return nil, nil, "empty_body"
	end
	if raw_text:sub(1, 3) == "MRS" then
		return nil, nil, "mrs_unsupported"
	end
	local text = raw_text:gsub("^\239\187\191", ""):gsub("\r\n", "\n"):gsub("\r", "\n")
	if text:find("^%s*<!DOCTYPE%s+[Hh][Tt][Mm][Ll]") or text:find("^%s*<[Hh][Tt][Mm][Ll]") then
		return nil, nil, "html_error_page"
	end

	local dom_exact, dom_suffix, dom_kw, dom_re, ip_cidrs, ports = {}, {}, {}, {}, {}, {}
	local seen = { dom = {}, sfx = {}, kw = {}, re = {}, ip = {}, port = {} }
	local function push_uniq(tbl, map, val)
		if val and val ~= "" and not map[val] then
			map[val] = true
			tbl[#tbl + 1] = val
		end
	end

	local function is_valid_cidr_or_ip(s)
		local ip, mask = s:match("^([^/]+)/(%d+)$")
		if ip and mask then
			local m = tonumber(mask)
			if api.datatypes.ip4addr(ip) and m and m >= 0 and m <= 32 then return s end
			if api.datatypes.ip6addr(ip) and m and m >= 0 and m <= 128 then return s end
			return nil
		end
		if api.datatypes.ip4addr(s) then return s .. "/32" end
		if api.datatypes.ip6addr(s) then return s .. "/128" end
		return nil
	end

	local in_payload = not text:find("\npayload:%s*\n") and not text:find("^payload:%s*\n")
	for raw_line in text:gmatch("[^\n]+") do
		local line = api.trim(raw_line)
		if not in_payload then
			if line:match("^payload:%s*$") then
				in_payload = true
			end
		elseif line ~= "" and line:sub(1, 1) ~= "#" and line:sub(1, 1) ~= "!" and line:sub(1, 2) ~= "//" and line:sub(1, 1) ~= ";" and line:sub(1, 1) ~= "[" and not line:find("##", 1, true) and not line:find("#@#", 1, true) and not line:find("#$#", 1, true) and line:sub(1, 2) ~= "@@" and not line:match("^payload:%s*") then
			-- Strip YAML list bullet "- " and wrapping quotes
			if line:sub(1, 2) == "- " or line:sub(1, 2) == "-\t" then
				line = api.trim(line:sub(3))
			end
			-- Strip inline trailing comment outside quotes
			if line:sub(1, 1) == "'" and line:find("'", 2, true) then
				line = line:match("^'(.-)'") or line
			elseif line:sub(1, 1) == '"' and line:find('"', 2, true) then
				line = line:match('^"(.-)"') or line
			else
				line = api.trim(line:gsub("%s+#.*$", ""))
			end
			line = api.trim(line)

			if line ~= "" then
				if line:find(",", 1, true) then
					local rtype, rval = line:match("^([^,]+),([^,]+)")
					rtype = rtype and api.trim(rtype):upper() or ""
					rval = rval and api.trim(rval) or ""
					if rval ~= "" then
						if rtype == "DOMAIN" then
							push_uniq(dom_exact, seen.dom, rval:lower())
						elseif rtype == "DOMAIN-SUFFIX" or rtype == "HOST-SUFFIX" then
							push_uniq(dom_suffix, seen.sfx, (rval:lower():gsub("^%+?%.", "")))
						elseif rtype == "DOMAIN-KEYWORD" or rtype == "HOST-KEYWORD" then
							push_uniq(dom_kw, seen.kw, rval:lower())
						elseif rtype == "DOMAIN-REGEX" then
							push_uniq(dom_re, seen.re, rval)
						elseif rtype == "IP-CIDR" or rtype == "IP-CIDR6" then
							local cidr = is_valid_cidr_or_ip(rval)
							if cidr then push_uniq(ip_cidrs, seen.ip, cidr) end
						elseif rtype == "DST-PORT" then
							local pnum = tonumber(rval)
							if pnum and pnum >= 1 and pnum <= 65535 then
								push_uniq(ports, seen.port, pnum)
							end
						elseif rtype == "HOST" then
							push_uniq(dom_exact, seen.dom, rval:lower())
						end
					end
				else
					local ag_dom = (line:sub(1, 2) == "||") and line:match("^||([%w%.%-_]+)%^") or nil
					local ag_exact = (not ag_dom and line:sub(1, 1) == "|") and line:match("^|https?://([%w%.%-_]+)[/%^]") or nil
					local cidr = (not ag_dom and not ag_exact) and is_valid_cidr_or_ip(line) or nil
					if ag_dom and ag_dom:find(".", 1, true) then
						push_uniq(dom_suffix, seen.sfx, ag_dom:lower())
					elseif ag_exact and ag_exact:find(".", 1, true) then
						push_uniq(dom_exact, seen.dom, ag_exact:lower())
					elseif cidr then
						push_uniq(ip_cidrs, seen.ip, cidr)
					elseif line:sub(1, 2) == "+." or line:sub(1, 2) == "*." then
						local d = line:sub(3):lower()
						if d ~= "" and not d:find("[%s/:]") then
							push_uniq(dom_suffix, seen.sfx, d)
						end
					elseif line:sub(1, 1) == "." then
						local d = line:sub(2):lower()
						if d ~= "" and not d:find("[%s/:]") then
							push_uniq(dom_suffix, seen.sfx, d)
						end
					elseif not line:find("[%s/]") and line:find(".", 1, true) and not line:find(":", 1, true) then
						push_uniq(dom_exact, seen.dom, line:lower())
					end
				end
			end
		end
	end

	local has_dom = (#dom_exact > 0) or (#dom_suffix > 0) or (#dom_kw > 0) or (#dom_re > 0)
	local has_ip = (#ip_cidrs > 0)
	local has_port = (#ports > 0)
	if not has_dom and not has_ip and not has_port then
		return nil, nil, "no_recognizable_rules"
	end

	local rule_obj = {}
	if #dom_exact > 0 then rule_obj.domain = dom_exact end
	if #dom_suffix > 0 then rule_obj.domain_suffix = dom_suffix end
	if #dom_kw > 0 then rule_obj.domain_keyword = dom_kw end
	if #dom_re > 0 then rule_obj.domain_regex = dom_re end
	if #ip_cidrs > 0 then rule_obj.ip_cidr = ip_cidrs end
	if #ports > 0 then rule_obj.port = ports end

	local cat = nil
	if has_dom and not has_ip and not has_port then
		cat = "geosite"
	elseif has_ip and not has_dom and not has_port then
		cat = "geoip"
	end

	local out_tbl = {
		version = 2,
		rules = { rule_obj },
	}
	return api.jsonc.stringify(out_tbl), cat, nil
end


function validate_ruleset_file_integrity(fpath, expected_fmt)
	if type(fpath) ~= "string" or fpath == "" or not api.fs.access(fpath) then
		return false, "missing"
	end
	local sz = tonumber(api.fs.stat(fpath, "size") or 0) or 0
	if sz < 8 then
		return false, "too_small"
	end
	local f = io.open(fpath, "rb")
	if not f then return false, "open_failed" end
	local head = f:read(512) or ""
	f:close()
	local head_low = head:lower()
	if head_low:find("<!doctype html", 1, true) or head_low:find("<html", 1, true) or head_low:find("<head>", 1, true) then
		return false, "html_error_page"
	end
	local is_srs = (expected_fmt == "binary") or (fpath:sub(-4):lower() == ".srs")
	if is_srs then
		-- Sing-Box compiled rule-set magic header is strictly 3 ASCII bytes "SRS" (0x53 0x52 0x53) + version byte (1..16)
		if head:sub(1, 3) ~= "SRS" then
			return false, "invalid_srs_magic"
		end
		local ver = head:byte(4) or 0
		if ver < 1 or ver > 32 then
			return false, "invalid_srs_version"
		end
		return true, "srs_v" .. tostring(ver)
	else
		local raw = api.fs.readfile(fpath) or ""
		local ok, tbl = pcall(api.jsonc.parse, raw)
		if not ok or type(tbl) ~= "table" or type(tbl.rules) ~= "table" then
			return false, "invalid_json_rules"
		end
		return true, "json_rules_" .. tostring(#tbl.rules)
	end
end

local function try_compile_ruleset_srs(json_path, srs_path)
	if (api.fs.stat(json_path, "size") or 0) <= 28 then
		return false
	end
	local sb_bin = api.finded_com("sing-box")
	if not sb_bin or sb_bin == "" then
		return false
	end
	local tmp_srs = srs_path .. ".tmp"
	local cmd = string.format("%s rule-set compile -o %s %s >/dev/null 2>&1",
		api.util.shellquote(sb_bin), api.util.shellquote(tmp_srs), api.util.shellquote(json_path))
	local rc = api.sys.call(cmd)
	if rc == 0 and validate_ruleset_file_integrity(tmp_srs, "binary") then
		os.rename(tmp_srs, srs_path)
		return true
	end
	api.remove(tmp_srs)
	return false
end

function ensure_clash_ruleset_cached(raw_url, fetch_url, no_run, force_refresh)
	local clean_u = api.trim(raw_url or "")
	if clean_u == "" then return nil, nil, nil end
	local digest = (api.md5_string and api.md5_string(clean_u)) or clean_u:gsub("[^%w]", "_"):sub(-24)
	local stem = CLASH_RULESET_CACHE_DIR .. "/clash_rs_" .. digest:sub(1, 16)
	local cache_path = stem .. ".json"
	local srs_path = stem .. ".srs"
	local meta_cat = nil

	local manifest = {}
	if api.fs.access(CLASH_RULESET_MANIFEST) then
		local m_ok, m_tbl = pcall(api.jsonc.parse, api.fs.readfile(CLASH_RULESET_MANIFEST) or "")
		if m_ok and type(m_tbl) == "table" then manifest = m_tbl end
	end
	local is_offline_dummy = false
	if type(manifest[clean_u]) == "table" then
		meta_cat = manifest[clean_u].category
		is_offline_dummy = (tonumber(manifest[clean_u].updated) == 0)
	end

	local has_srs = validate_ruleset_file_integrity(srs_path, "binary")
	local exists = validate_ruleset_file_integrity(cache_path, "source")
	if (has_srs or (exists and not is_offline_dummy)) and not force_refresh then
		if not has_srs and exists and not no_run then
			has_srs = try_compile_ruleset_srs(cache_path, srs_path)
		end
		if has_srs then
			return srs_path, meta_cat, "binary"
		end
		return cache_path, meta_cat, "source"
	end
	if no_run then
		if has_srs then
			return srs_path, meta_cat, "binary"
		end
		return cache_path, meta_cat, "source"
	end

	api.fs.mkdirr(CLASH_RULESET_CACHE_DIR)
	local tmp_dl = "/tmp/kwl_clash_rs_" .. digest:sub(1, 12) .. ".tmp"
	local dl_u = (fetch_url and fetch_url ~= "") and fetch_url or clean_u
	local target_existing = has_srs and srs_path or ((exists and not is_offline_dummy) and cache_path or nil)
	local dl_args = { "-skfL", "--connect-timeout 3", "--max-time 8", "--dump-header -", "-w '\n%{http_code}'" }
	if target_existing and api.build_conditional_curl_headers then
		for _, ch in ipairs(api.build_conditional_curl_headers(dl_u, target_existing, false)) do
			dl_args[#dl_args + 1] = ch
		end
	end
	local rc, raw_hdr_out = api.curl_auto(dl_u, tmp_dl, dl_args)
	local rs_http_code = (type(raw_hdr_out) == "string") and tonumber(raw_hdr_out:match("(%d%d%d)%s*$")) or nil
	if rc == 0 and rs_http_code == 304 and target_existing then
		api.remove(tmp_dl)
		if api.record_etag_304_ram_hit then
			pcall(api.record_etag_304_ram_hit, "clash_rs:" .. digest:sub(1, 10), dl_u)
		end
		if has_srs then
			return srs_path, meta_cat, "binary"
		end
		return cache_path, meta_cat, "source"
	end
	local ok_conv = false
	if rc == 0 and api.fs.access(tmp_dl) then
		local ok_bin_srs = validate_ruleset_file_integrity(tmp_dl, "binary")
		if ok_bin_srs then
			-- Atomic swap of verified .srs binary rule-set (never overwrites cache with HTML error pages!)
			local tmp_srs = srs_path .. ".tmp"
			api.fs.writefile(tmp_srs, api.fs.readfile(tmp_dl) or "")
			os.rename(tmp_srs, srs_path)
			has_srs = true
			manifest[clean_u] = {
				path = srs_path,
				format = "binary",
				category = meta_cat,
				updated = os.time(),
			}
			api.fs.writefile(CLASH_RULESET_MANIFEST, api.jsonc.stringify(manifest))
			if api.save_http_etag_from_headers and type(raw_hdr_out) == "string" then
				pcall(api.save_http_etag_from_headers, dl_u, raw_hdr_out)
			end
			ok_conv = true
		else
			local body = api.fs.readfile(tmp_dl)
			local json_str, cat, err = convert_clash_ruleset_to_singbox(body)
			if json_str and json_str ~= "" then
				local tmp_js = cache_path .. ".tmp"
				api.fs.writefile(tmp_js, json_str)
				if validate_ruleset_file_integrity(tmp_js, "source") then
					os.rename(tmp_js, cache_path)
					has_srs = try_compile_ruleset_srs(cache_path, srs_path)
				else
					pcall(api.fs.remove, tmp_js)
				end
			meta_cat = cat
			manifest[clean_u] = {
				path = has_srs and srs_path or cache_path,
				format = has_srs and "binary" or "source",
				category = cat,
				updated = os.time(),
			}
			api.fs.writefile(CLASH_RULESET_MANIFEST, api.jsonc.stringify(manifest))
			if api.save_http_etag_from_headers and type(raw_hdr_out) == "string" then
				pcall(api.save_http_etag_from_headers, dl_u, raw_hdr_out)
			end
			ok_conv = true
			elseif err == "mrs_unsupported" then
				api.log(" * 简洁分流规则源跳过：" .. clean_u .. "（不支持二进制 .mrs 格式，请改用 .srs / .json / .yaml / .list）")
			else
				api.log(" * 外部规则集防毒化拦截：" .. clean_u .. " 返回了无效内容或报错页，已安全保留上一份离线缓存。")
			end
		end
	end
	api.remove(tmp_dl)

	if not ok_conv and not exists and not has_srs then
		-- Write a valid empty Sing-Box v2 rule-set so core boot never crashes while offline
		api.fs.writefile(cache_path, '{"version":2,"rules":[]}')
		manifest[clean_u] = {
			path = cache_path,
			format = "source",
			category = meta_cat,
			updated = 0,
		}
		api.fs.writefile(CLASH_RULESET_MANIFEST, api.jsonc.stringify(manifest))
	end
	if has_srs then
		return srs_path, meta_cat, "binary"
	end
	return cache_path, meta_cat, "source"
end

function get_ruleset_cache_status()
	local sb_db = api.CACHE_PATH .. "/singbox_global.db"
	local sb_sz = api.fs.stat(sb_db, "size") or 0
	local sb_mt = api.fs.stat(sb_db, "mtime") or 0
	local clash_cnt = 0
	if api.fs.access(CLASH_RULESET_MANIFEST) then
		local ok, tbl = pcall(api.jsonc.parse, api.fs.readfile(CLASH_RULESET_MANIFEST) or "")
		if ok and type(tbl) == "table" then
			for _, _ in pairs(tbl) do clash_cnt = clash_cnt + 1 end
		end
	end
	return {
		singbox_db_bytes = sb_sz,
		singbox_db_mtime = sb_mt,
		clash_converted_count = clash_cnt,
	}
end

SIMPLE_RULE_SETS = {
	-- Common & Regions
	{ key = "geosite/geolocation-cn", label = "GeoSite · geolocation-cn (China, by geography)", group = "Common & Regions" },
	{ key = "geosite/cn", label = "GeoSite · cn (China, broad)", group = "Common & Regions" },
	{ key = "geosite/tld-cn", label = "GeoSite · tld-cn (China TLDs)", group = "Common & Regions" },
	{ key = "geosite/geolocation-!cn", label = "GeoSite · geolocation-!cn (Non-China)", group = "Common & Regions" },
	{ key = "geosite/gfw", label = "GeoSite · gfw (GFW List)", group = "Common & Regions" },
	{ key = "geosite/private", label = "GeoSite · private (LAN)", group = "Common & Regions" },
	{ key = "geosite/category-ads-all", label = "GeoSite · category-ads-all (Ads)", group = "Common & Regions" },
	{ key = "geosite/category-scholar-!cn", label = "GeoSite · category-scholar-!cn (Academic)", group = "Common & Regions" },
	{ key = "geosite/category-speedtest", label = "GeoSite · category-speedtest (Speedtest)", group = "Common & Regions" },
	{ key = "geosite/category-porn", label = "GeoSite · category-porn (Adult)", group = "Common & Regions" },

	-- AI Services
	{ key = "geosite/category-ai-!cn", label = "GeoSite · category-ai-!cn (AI Services)", group = "AI Services" },
	{ key = "geosite/openai", label = "GeoSite · openai (ChatGPT / OpenAI)", group = "AI Services" },
	{ key = "geosite/anthropic", label = "GeoSite · anthropic (Claude)", group = "AI Services" },
	{ key = "geosite/google", label = "GeoSite · google (Google / Gemini)", group = "AI Services" },
	{ key = "geosite/xai", label = "GeoSite · xai (Grok)", group = "AI Services" },
	{ key = "geosite/perplexity", label = "GeoSite · perplexity", group = "AI Services" },
	{ key = "geosite/huggingface", label = "GeoSite · huggingface", group = "AI Services" },
	{ key = "geosite/deepseek", label = "GeoSite · deepseek", group = "AI Services" },
	{ key = "geosite/apple-intelligence", label = "GeoSite · apple-intelligence", group = "AI Services" },

	-- Streaming & Media
	{ key = "geosite/category-media", label = "GeoSite · category-media (Media)", group = "Streaming & Media" },
	{ key = "geosite/category-entertainment", label = "GeoSite · category-entertainment", group = "Streaming & Media" },
	{ key = "geosite/youtube", label = "GeoSite · youtube", group = "Streaming & Media" },
	{ key = "geosite/netflix", label = "GeoSite · netflix", group = "Streaming & Media" },
	{ key = "geosite/disney", label = "GeoSite · disney (Disney+)", group = "Streaming & Media" },
	{ key = "geosite/spotify", label = "GeoSite · spotify", group = "Streaming & Media" },
	{ key = "geosite/tiktok", label = "GeoSite · tiktok", group = "Streaming & Media" },
	{ key = "geosite/hbo", label = "GeoSite · hbo (HBO Max)", group = "Streaming & Media" },
	{ key = "geosite/primevideo", label = "GeoSite · primevideo (Prime Video)", group = "Streaming & Media" },
	{ key = "geosite/hulu", label = "GeoSite · hulu", group = "Streaming & Media" },
	{ key = "geosite/twitch", label = "GeoSite · twitch", group = "Streaming & Media" },
	{ key = "geosite/bahamut", label = "GeoSite · bahamut (Taiwan)", group = "Streaming & Media" },
	{ key = "geosite/abema", label = "GeoSite · abema (Japan)", group = "Streaming & Media" },
	{ key = "geosite/niconico", label = "GeoSite · niconico (Japan)", group = "Streaming & Media" },
	{ key = "geosite/dailymotion", label = "GeoSite · dailymotion", group = "Streaming & Media" },

	-- Social & Messaging
	{ key = "geosite/category-social-media-!cn", label = "GeoSite · category-social-media-!cn", group = "Social & Messaging" },
	{ key = "geosite/telegram", label = "GeoSite · telegram", group = "Social & Messaging" },
	{ key = "geosite/twitter", label = "GeoSite · twitter (X)", group = "Social & Messaging" },
	{ key = "geosite/facebook", label = "GeoSite · facebook (Meta)", group = "Social & Messaging" },
	{ key = "geosite/instagram", label = "GeoSite · instagram", group = "Social & Messaging" },
	{ key = "geosite/discord", label = "GeoSite · discord", group = "Social & Messaging" },
	{ key = "geosite/reddit", label = "GeoSite · reddit", group = "Social & Messaging" },
	{ key = "geosite/whatsapp", label = "GeoSite · whatsapp", group = "Social & Messaging" },
	{ key = "geosite/signal", label = "GeoSite · signal", group = "Social & Messaging" },
	{ key = "geosite/line", label = "GeoSite · line", group = "Social & Messaging" },
	{ key = "geosite/messenger", label = "GeoSite · messenger", group = "Social & Messaging" },
	{ key = "geosite/linkedin", label = "GeoSite · linkedin", group = "Social & Messaging" },

	-- Gaming Platforms
	{ key = "geosite/category-games", label = "GeoSite · category-games", group = "Gaming Platforms" },
	{ key = "geosite/category-games@cn", label = "GeoSite · category-games@cn (CN Direct)", group = "Gaming Platforms" },
	{ key = "geosite/steam", label = "GeoSite · steam", group = "Gaming Platforms" },
	{ key = "geosite/playstation", label = "GeoSite · playstation", group = "Gaming Platforms" },
	{ key = "geosite/xbox", label = "GeoSite · xbox", group = "Gaming Platforms" },
	{ key = "geosite/nintendo", label = "GeoSite · nintendo", group = "Gaming Platforms" },
	{ key = "geosite/epicgames", label = "GeoSite · epicgames", group = "Gaming Platforms" },
	{ key = "geosite/ea", label = "GeoSite · ea (Electronic Arts)", group = "Gaming Platforms" },
	{ key = "geosite/blizzard", label = "GeoSite · blizzard", group = "Gaming Platforms" },

	-- Cloud, Dev & OS
	{ key = "geosite/category-dev", label = "GeoSite · category-dev", group = "Cloud & Development" },
	{ key = "geosite/github", label = "GeoSite · github", group = "Cloud & Development" },
	{ key = "geosite/gitlab", label = "GeoSite · gitlab", group = "Cloud & Development" },
	{ key = "geosite/docker", label = "GeoSite · docker", group = "Cloud & Development" },
	{ key = "geosite/cloudflare", label = "GeoSite · cloudflare", group = "Cloud & Development" },
	{ key = "geosite/aws", label = "GeoSite · aws (Amazon Web Services)", group = "Cloud & Development" },
	{ key = "geosite/apple", label = "GeoSite · apple", group = "Cloud & Development" },
	{ key = "geosite/microsoft", label = "GeoSite · microsoft", group = "Cloud & Development" },

	-- Finance & Payments
	{ key = "geosite/category-finance", label = "GeoSite · category-finance", group = "Finance & Payments" },
	{ key = "geosite/category-cryptocurrency", label = "GeoSite · category-cryptocurrency", group = "Finance & Payments" },
	{ key = "geosite/paypal", label = "GeoSite · paypal", group = "Finance & Payments" },
	{ key = "geosite/stripe", label = "GeoSite · stripe", group = "Finance & Payments" },

	-- Mainland China Services
	{ key = "geosite/baidu", label = "GeoSite · baidu", group = "Mainland China" },
	{ key = "geosite/alibaba", label = "GeoSite · alibaba", group = "Mainland China" },
	{ key = "geosite/tencent", label = "GeoSite · tencent", group = "Mainland China" },
	{ key = "geosite/bilibili", label = "GeoSite · bilibili", group = "Mainland China" },
	{ key = "geosite/douyin", label = "GeoSite · douyin", group = "Mainland China" },
	{ key = "geosite/iqiyi", label = "GeoSite · iqiyi", group = "Mainland China" },
	{ key = "geosite/youku", label = "GeoSite · youku", group = "Mainland China" },
	{ key = "geosite/netease", label = "GeoSite · netease (NetEase / 163 Music)", group = "Mainland China" },

	-- GeoIP Services
	{ key = "geoip/cn", label = "GeoIP · cn (China)", group = "GeoIP · Services" },
	{ key = "geoip/private", label = "GeoIP · private (LAN)", group = "GeoIP · Services" },
	{ key = "geoip/telegram", label = "GeoIP · telegram", group = "GeoIP · Services" },
	{ key = "geoip/google", label = "GeoIP · google (Google / YouTube)", group = "GeoIP · Services" },
	{ key = "geoip/netflix", label = "GeoIP · netflix", group = "GeoIP · Services" },
	{ key = "geoip/twitter", label = "GeoIP · twitter (X)", group = "GeoIP · Services" },
	{ key = "geoip/facebook", label = "GeoIP · facebook (Meta)", group = "GeoIP · Services" },
	{ key = "geoip/cloudflare", label = "GeoIP · cloudflare", group = "GeoIP · Services" },
	{ key = "geoip/cloudfront", label = "GeoIP · cloudfront (AWS CDN)", group = "GeoIP · Services" },
	{ key = "geoip/fastly", label = "GeoIP · fastly (CDN)", group = "GeoIP · Services" },
	{ key = "geoip/tor", label = "GeoIP · tor", group = "GeoIP · Services" },

	-- GeoIP Countries & Regions
	{ key = "geoip/hk", label = "GeoIP · hk", group = "GeoIP · Regions" },
	{ key = "geoip/tw", label = "GeoIP · tw", group = "GeoIP · Regions" },
	{ key = "geoip/jp", label = "GeoIP · jp", group = "GeoIP · Regions" },
	{ key = "geoip/sg", label = "GeoIP · sg", group = "GeoIP · Regions" },
	{ key = "geoip/kr", label = "GeoIP · kr", group = "GeoIP · Regions" },
	{ key = "geoip/us", label = "GeoIP · us", group = "GeoIP · Regions" },
	{ key = "geoip/gb", label = "GeoIP · gb", group = "GeoIP · Regions" },
	{ key = "geoip/de", label = "GeoIP · de", group = "GeoIP · Regions" },
	{ key = "geoip/fr", label = "GeoIP · fr", group = "GeoIP · Regions" },
	{ key = "geoip/nl", label = "GeoIP · nl", group = "GeoIP · Regions" },
	{ key = "geoip/ru", label = "GeoIP · ru", group = "GeoIP · Regions" },
	{ key = "geoip/ca", label = "GeoIP · ca", group = "GeoIP · Regions" },
	{ key = "geoip/au", label = "GeoIP · au", group = "GeoIP · Regions" },
	{ key = "geoip/ae", label = "GeoIP · ae", group = "GeoIP · Regions" },
	{ key = "geoip/ar", label = "GeoIP · ar", group = "GeoIP · Regions" },
	{ key = "geoip/at", label = "GeoIP · at", group = "GeoIP · Regions" },
	{ key = "geoip/be", label = "GeoIP · be", group = "GeoIP · Regions" },
	{ key = "geoip/br", label = "GeoIP · br", group = "GeoIP · Regions" },
	{ key = "geoip/ch", label = "GeoIP · ch", group = "GeoIP · Regions" },
	{ key = "geoip/cz", label = "GeoIP · cz", group = "GeoIP · Regions" },
	{ key = "geoip/dk", label = "GeoIP · dk", group = "GeoIP · Regions" },
	{ key = "geoip/es", label = "GeoIP · es", group = "GeoIP · Regions" },
	{ key = "geoip/fi", label = "GeoIP · fi", group = "GeoIP · Regions" },
	{ key = "geoip/id", label = "GeoIP · id", group = "GeoIP · Regions" },
	{ key = "geoip/ie", label = "GeoIP · ie", group = "GeoIP · Regions" },
	{ key = "geoip/il", label = "GeoSite/IP · il", group = "GeoIP · Regions" },
	{ key = "geoip/in", label = "GeoIP · in", group = "GeoIP · Regions" },
	{ key = "geoip/it", label = "GeoIP · it", group = "GeoIP · Regions" },
	{ key = "geoip/mx", label = "GeoIP · mx", group = "GeoIP · Regions" },
	{ key = "geoip/my", label = "GeoIP · my", group = "GeoIP · Regions" },
	{ key = "geoip/no", label = "GeoIP · no", group = "GeoIP · Regions" },
	{ key = "geoip/nz", label = "GeoIP · nz", group = "GeoIP · Regions" },
	{ key = "geoip/ph", label = "GeoIP · ph", group = "GeoIP · Regions" },
	{ key = "geoip/pl", label = "GeoIP · pl", group = "GeoIP · Regions" },
	{ key = "geoip/pt", label = "GeoIP · pt", group = "GeoIP · Regions" },
	{ key = "geoip/sa", label = "GeoIP · sa", group = "GeoIP · Regions" },
	{ key = "geoip/se", label = "GeoIP · se", group = "GeoIP · Regions" },
	{ key = "geoip/th", label = "GeoIP · th", group = "GeoIP · Regions" },
	{ key = "geoip/tr", label = "GeoIP · tr", group = "GeoIP · Regions" },
	{ key = "geoip/ua", label = "GeoIP · ua", group = "GeoIP · Regions" },
	{ key = "geoip/vn", label = "GeoIP · vn", group = "GeoIP · Regions" },
	{ key = "geoip/za", label = "GeoIP · za", group = "GeoIP · Regions" },
}
-- Fix label typo if any
for _, item in ipairs(SIMPLE_RULE_SETS) do
	if item.key == "geoip/il" then item.label = "GeoIP · il" end
end

DEFAULT_PRESETS = {
	{
		id = "spl_adblock",
		remarks = "去广告",
		alt_remarks = { "广告拦截" },
		enabled = "1",
		rule_sets = { "geosite/category-ads-all" },
		node = "_blackhole",
	},
	{
		id = "spl_direct",
		remarks = "国内直连",
		enabled = "1",
		rule_sets = { "geosite/private", "geosite/geolocation-cn", "geosite/cn", "geoip/private", "geoip/cn" },
		node = "_direct",
	},
	{
		id = "spl_ai",
		remarks = "AI 服务",
		enabled = "1",
		rule_sets = { "geosite/category-ai-!cn", "geosite/openai", "geosite/anthropic", "geosite/apple-intelligence" },
		node = "_ai_sticky",
	},
	{
		id = "spl_media",
		remarks = "流媒体",
		enabled = "1",
		rule_sets = { "geosite/youtube", "geosite/netflix", "geosite/disney", "geosite/spotify", "geosite/tiktok", "geoip/netflix" },
		node = "_default",
	},
	{
		id = "spl_tg",
		remarks = "Telegram",
		enabled = "1",
		rule_sets = { "geosite/telegram", "geoip/telegram" },
		node = "_default",
	},
	{
		id = "spl_proxy",
		remarks = "海外代理",
		enabled = "1",
		rule_sets = { "geosite/geolocation-!cn", "geosite/gfw", "geoip/google", "geoip/twitter" },
		node = "_default",
	},
}

RETURNHOME_PRESETS = {
	{
		id = "spl_rh_lan",
		remarks = "局域网直连",
		enabled = "1",
		rule_sets = { "geosite/private", "geoip/private" },
		node = "_direct",
	},
	{
		id = "spl_adblock",
		remarks = "去广告",
		alt_remarks = { "广告拦截" },
		enabled = "1",
		rule_sets = { "geosite/category-ads-all" },
		node = "_blackhole",
	},
	{
		id = "spl_rh_bt",
		remarks = "BT 直连防跑家宽",
		enabled = "1",
		protocol = "bittorrent",
		node = "_direct",
	},
	{
		id = "spl_rh_media",
		remarks = "国内影音与音乐解锁",
		enabled = "1",
		rule_sets = { "geosite/bilibili", "geosite/iqiyi", "geosite/youku", "geosite/douyin", "geosite/netease", "geosite/tencent" },
		domains = { "full:connect.rom.miui.com" },
		node = "_default",
	},
	{
		id = "spl_rh_cn",
		remarks = "国内常规网站与 IP",
		enabled = "1",
		rule_sets = { "geosite/geolocation-cn", "geosite/cn", "geoip/cn" },
		node = "_default",
	},
}


GAMING_SPLIT_PRESETS = {
	{
		id = "spl_game_dl",
		remarks = "游戏下载 CDN 直连",
		enabled = "1",
		rule_sets = { "geosite/category-games@cn" },
		domains = {
			"steamcontent.com",
			"steamserver.net",
			"dl.steam.clngaa.com",
			"st.dl.eccdnx.com",
			"st.dl.bscstorage.net",
			"st.dl.pinyuncloud.com",
			"cdn-ws.content.steamchina.com",
			"cdn-qc.content.steamchina.com",
			"cdn-ali.content.steamchina.com",
			"steampipe.steamcontent.tnkjmec.com",
			"alibaba.cdn.steampipe.steamcontent.com",
			"assets1.xboxlive.cn",
			"assets2.xboxlive.cn",
			"dlassets.xboxlive.cn",
			"gst.prod.dl.playstation.net",
		},
		ip_cidrs = {
			"45.121.184.0/24",
			"103.10.124.0/23",
			"103.28.54.0/24",
			"146.66.152.0/24",
			"146.66.155.0/24",
			"153.254.86.0/24",
			"155.133.224.0/22",
			"155.133.230.0/24",
			"155.133.232.0/23",
			"155.133.234.0/24",
			"155.133.236.0/22",
			"155.133.240.0/23",
			"155.133.244.0/23",
			"155.133.246.0/24",
			"155.133.248.0/21",
			"162.254.192.0/21",
			"185.25.182.0/23",
			"190.217.32.0/22",
			"192.69.96.0/22",
			"205.185.194.0/24",
			"205.196.6.0/24",
			"208.64.200.0/22",
			"208.78.164.0/22",
		},
		node = "_direct",
	},
	{
		id = "spl_game_proxy",
		remarks = "游戏商店与联机",
		enabled = "1",
		rule_sets = {
			"geosite/steam",
			"geosite/epicgames",
			"geosite/playstation",
			"geosite/xbox",
			"geosite/nintendo",
			"geosite/ea",
			"geosite/blizzard",
		},
		node = "_default",
	},
}

function has_gaming_split_presets()
	local has_dl, has_px = false, false
	api.uci_foreach_c("simple_shunt_rule", function(r)
		local id = r[".name"] or ""
		local rmk = r.remarks or ""
		if id == "spl_game_dl" or rmk == "游戏下载 CDN 直连" then has_dl = true end
		if id == "spl_game_proxy" or rmk == "游戏商店与联机" then has_px = true end
	end)
	return has_dl and has_px
end

SINGLETON_ID = "simpleshunt"

function is_simple_shunt(node)
	return node and node.protocol == "_shunt"
end

function check_kernel_bypass_safety(shunt_node)
	if type(shunt_node) == "string" then
		shunt_node = api.uci_get_c(shunt_node)
	end
	if not shunt_node or shunt_node.protocol ~= "_shunt" or (shunt_node.simple_takeover or "1") ~= "1" then
		return false, "not_takeover"
	end
	if api.is_returnhome_mode() then
		return false, "returnhome"
	end
	local mode = shunt_node.simple_kernel_bypass or "auto"
	if mode == "0" or mode == "disable" then
		return false, "disabled"
	end
	if mode == "1" or mode == "force" then
		return true, "forced"
	end
	local inner_fakedns = api.is_fakedns_enabled(shunt_node)
	local conflict_rule = nil
	api.uci_foreach_c("simple_shunt_rule", function(r)
		if conflict_rule or r.enabled == "0" then return end
		local target = r.node or ""
		if target == "" or target == "_direct" then return end
		if r.protocol and r.protocol ~= "" then
			local p_str = type(r.protocol) == "table" and table.concat(r.protocol, " ") or tostring(r.protocol)
			if p_str:match("%S") then
				conflict_rule = "l7_rule:" .. (r.remarks or r[".name"])
				return false
			end
		end
		if r.sources and ((type(r.sources) == "table" and #r.sources > 0) or tostring(r.sources):match("%S")) then
			if not inner_fakedns then
				conflict_rule = "source_rule:" .. (r.remarks or r[".name"])
				return false
			end
		end
	end)
	if conflict_rule then
		return false, conflict_rule
	end
	return true, "auto"
end

function is_cn_dns_fallback_enabled(shunt_node)
	if type(shunt_node) == "string" then
		shunt_node = api.uci_get_c(shunt_node)
	end
	if not shunt_node or api.is_returnhome_mode() then
		return false
	end
	if (shunt_node.simple_takeover or "1") == "0" then
		return (api.uci_get_c("@global[0]", "chn_list") or "direct") == "direct"
	end
	local mode = shunt_node.simple_kernel_bypass or "auto"
	return (mode ~= "0" and mode ~= "disable")
end


function get_active_scenario_presets(force_mode)
	local is_rh = (force_mode == "returnhome") or (force_mode ~= "outbound" and api.is_returnhome_mode())
	return is_rh and RETURNHOME_PRESETS or DEFAULT_PRESETS
end

-- Check whether existing rules are purely untouched built-in presets of a given list
local function rules_match_only_builtin(preset_list)
	local function list_equal(a, b)
		local aa, bb = to_array(a), to_array(b)
		if #aa ~= #bb then return false end
		for i = 1, #aa do
			if aa[i] ~= bb[i] then return false end
		end
		return true
	end
	local allowed_ids, allowed_rmks = {}, {}
	for _, p in ipairs(preset_list) do
		allowed_ids[p.id] = p
		allowed_rmks[p.remarks] = p
		if type(p.alt_remarks) == "table" then
			for _, ar in ipairs(p.alt_remarks) do
				allowed_rmks[ar] = p
			end
		end
	end
	local function is_user_top_overlay_id(rid)
		return rid == "spl_pin_block" or rid == "spl_pin_direct" or rid == "spl_pin_proxy"
			or (rid and (rid:find("^spl_dev_") ~= nil or rid:find("^spl_dd_") ~= nil)) or false
	end
	local count = 0
	local all_builtin = true
	api.uci:foreach(api.c_config, "simple_shunt_rule", function(r)
		if is_user_top_overlay_id(r[".name"]) then
			return
		end
		count = count + 1
		local p = allowed_ids[r[".name"]] or allowed_rmks[r.remarks or ""]
		if not p then
			all_builtin = false
			return false
		end
		local node_ok = (not r.node) or (r.node == (p.node or "_default")) or (p.id == "spl_ai" and (r.node == "_default" or r.node == "_ai_sticky"))
		if (not node_ok)
			or (r.enabled or "1") ~= (p.enabled or "1")
			or not list_equal(r.rule_sets, p.rule_sets)
			or not list_equal(r.domains, p.domains)
			or not list_equal(r.ip_cidrs, p.ip_cidrs)
			or (r.protocol or "") ~= (p.protocol or "")
			or (r.network and r.network ~= "" and r.network ~= "tcp,udp")
			or (r.inbound and r.inbound ~= "")
			or r.warp_exit == "1"
			or r.proxy_tag or r.fallback_nodes or r.rule_set_urls or r.sources or r.port or r.invert == "1" then
			all_builtin = false
			return false
		end
	end)
	return all_builtin, count
end

function write_preset_rule(uci, cfg, uid, p)
	uci:section(cfg, "simple_shunt_rule", uid)
	if p.enabled and p.enabled ~= "1" then
		uci:set(cfg, uid, "enabled", p.enabled)
	end
	uci:set(cfg, uid, "remarks", p.remarks)
	if p.rule_sets and #p.rule_sets > 0 then
		uci:set_list(cfg, uid, "rule_sets", p.rule_sets)
	end
	if p.domains and #p.domains > 0 then
		uci:set_list(cfg, uid, "domains", p.domains)
	end
	if p.ip_cidrs and #p.ip_cidrs > 0 then
		uci:set_list(cfg, uid, "ip_cidrs", p.ip_cidrs)
	end
	if p.protocol and p.protocol ~= "" then
		uci:set(cfg, uid, "protocol", p.protocol)
	end
	uci:set(cfg, uid, "node", p.node or "_default")
end

-- Auto-switch untouched built-in presets when global network_mode flips between outbound and returnhome
function sync_presets_for_scenario(target_mode, force_replace)
	local uci = api.uci
	local cfg = api.c_config
	local want_rh = (target_mode == "returnhome")
	local src_presets = want_rh and DEFAULT_PRESETS or RETURNHOME_PRESETS
	local dst_presets = want_rh and RETURNHOME_PRESETS or DEFAULT_PRESETS
	if not force_replace then
		local pure_src, cnt = rules_match_only_builtin(src_presets)
		if not pure_src and cnt > 0 then
			return false
		end
	end
	local rm_ids = {}
	local kept_top_ids = {}
	uci:foreach(cfg, "simple_shunt_rule", function(r)
		local rid = r[".name"] or ""
		if rid == "spl_pin_block" or rid == "spl_pin_direct" or rid == "spl_pin_proxy"
			or rid:find("^spl_dev_") or rid:find("^spl_dd_") then
			kept_top_ids[#kept_top_ids + 1] = rid
		else
			rm_ids[#rm_ids + 1] = rid
		end
	end)
	for _, rid in ipairs(rm_ids) do
		uci:delete(cfg, rid)
	end
	for _, p in ipairs(dst_presets) do
		write_preset_rule(uci, cfg, p.id, p)
	end
	if #kept_top_ids > 0 then
		local base_idx = nil
		uci:foreach(cfg, "simple_shunt_rule", function(r)
			local ri = tonumber(r[".index"])
			if ri and (not base_idx or ri < base_idx) then base_idx = ri end
		end)
		base_idx = base_idx or 0
		for idx, tid in ipairs(kept_top_ids) do
			pcall(function() uci:reorder(cfg, tid, base_idx + idx - 1) end)
		end
	end
	return true
end

-- Check which built-in presets of the active scenario are missing
function get_missing_default_presets(force_mode)
	local active_presets = get_active_scenario_presets(force_mode)
	local existing_ids = {}
	local existing_remarks = {}
	api.uci_foreach_c("simple_shunt_rule", function(r)
		if r[".name"] then existing_ids[r[".name"]] = true end
		if r.remarks and r.remarks ~= "" then existing_remarks[r.remarks] = true end
	end)
	local missing = {}
	for _, p in ipairs(active_presets) do
		local has_alt = false
		if type(p.alt_remarks) == "table" then
			for _, ar in ipairs(p.alt_remarks) do
				if existing_remarks[ar] then
					has_alt = true
					break
				end
			end
		end
		if not existing_ids[p.id] and not existing_remarks[p.remarks] and not has_alt then
			missing[#missing + 1] = p
		end
	end
	return missing
end

local function is_usable_proxy_target(id, valid_map, avail_cache)
	if not id or id == "" or id:find("^_") then
		return false
	end
	local e = valid_map and valid_map[id]
	if e then
		if e.protocol == "_shunt" then
			return false
		end
		if e.node_type == "normal" or e.protocol == "_urltest" or e.protocol == "_iface" then
			local t = e.type or ""
			if avail_cache[t] == nil then
				avail_cache[t] = api.is_node_type_available(t)
			end
			return avail_cache[t] == true
		end
		return false
	end
	local s = api.uci_get_c(id)
	if s and s[".type"] == "socks" and s.enabled == "1" and s.node and s.node ~= "" then
		return true
	end
	return false
end

function get_active_proxy_node_id(prefer_node_id, valid_list, valid_map, avail_cache)
	local default_acl_on = api.get_cache_var("ENABLED_DEFAULT_ACL") == "1"
	local global_enabled = api.uci_get_c("@global[0]", "enabled") == "1"
	if not default_acl_on and not global_enabled then
		return nil
	end

	if not valid_list then
		valid_list = api.get_valid_nodes()
	end
	if not valid_map then
		valid_map = {}
		for _, e in ipairs(valid_list) do
			valid_map[e[".name"]] = e
		end
	end
	avail_cache = avail_cache or {}

	local run_node = default_acl_on and (api.get_cache_var("ACL_GLOBAL_node") or "") or ""
	local cfg_node = (prefer_node_id and prefer_node_id ~= "") and prefer_node_id or (api.uci_get_c("@global[0]", "node") or "")

	if is_usable_proxy_target(cfg_node, valid_map, avail_cache) then
		if default_acl_on and (run_node == "socks_failover" or (api.get_cache_var("FAILOVER_ACTIVE") == "1" and api.get_cache_var("FAILOVER_TARGET") == "global")) and api.get_cache_var("FAILOVER_MAIN_NODE") == cfg_node then
			local fo_live = api.get_cache_var("socks_failover") or ""
			if is_usable_proxy_target(fo_live, valid_map, avail_cache) then
				return fo_live
			end
		end
		return cfg_node
	end

	if default_acl_on and run_node ~= "" then
		if run_node == "socks_failover" then
			local fo_live = api.get_cache_var("socks_failover") or api.get_cache_var("FAILOVER_MAIN_NODE") or ""
			if is_usable_proxy_target(fo_live, valid_map, avail_cache) then
				return fo_live
			end
		elseif is_usable_proxy_target(run_node, valid_map, avail_cache) then
			return run_node
		end
	end

	return nil
end

function get_first_proxy_node_id(prefer_node_id)
	local valid_list = api.get_valid_nodes()
	local valid_map = {}
	for _, e in ipairs(valid_list) do
		valid_map[e[".name"]] = e
	end
	local avail_cache = {}

	local active_id = get_active_proxy_node_id(prefer_node_id, valid_list, valid_map, avail_cache)
	if active_id then
		return active_id
	end

	local first_norm = api.get_first_normal_node()
	if first_norm then
		return first_norm[".name"]
	end

	for _, e in ipairs(valid_list) do
		if e.protocol == "_urltest" then
			local t = e.type or ""
			if avail_cache[t] == nil then
				avail_cache[t] = api.is_node_type_available(t)
			end
			if avail_cache[t] then
				return e[".name"]
			end
		end
	end

	local first_socks = nil
	api.uci_foreach_c("socks", function(s)
		if not first_socks and s.enabled == "1" and s.node and s.node ~= "" and s.node ~= "default" then
			first_socks = s[".name"]
		end
	end)
	return first_socks
end

function rewrite_direct_ruleset_url(url)
	local u = api.trim(url or "")
	if u == "" then return u end

	if api.rewrite_github_raw_jsdelivr then
		local jsd = api.rewrite_github_raw_jsdelivr(u, "cdn.jsdelivr.net")
		if jsd then return jsd end
	end

	if u:find("^https://raw%.githubusercontent%.com/") or u:find("^https://github%.com/") then
		return DEFAULT_FALLBACK_GH_PROXY .. u
	end

	return u
end

function get_bootstrap_proxy_node_id(prefer_shunt_id)
	local valid_list = api.get_valid_nodes()
	local normal_map = {}
	local avail_cache = {}
	for _, e in ipairs(valid_list) do
		if e.node_type == "normal" then
			local t = e.type or ""
			if avail_cache[t] == nil then
				avail_cache[t] = api.is_node_type_available(t)
			end
			if avail_cache[t] then
				normal_map[e[".name"]] = e
			end
		end
	end
	if not next(normal_map) then
		return nil
	end

	local wg_fallback = nil
	local function pick(id)
		if not id or id == "" or id:find("^_") then return nil end
		local item = normal_map[id]
		if not item then return nil end
		if item.protocol == "wireguard" then
			wg_fallback = wg_fallback or id
			return nil
		end
		return id
	end

	local snode = (prefer_shunt_id and prefer_shunt_id ~= "") and api.uci_get_c(prefer_shunt_id) or nil
	if snode and snode[".type"] == "socks" and snode.node then
		snode = api.uci_get_c(snode.node)
	end
	if not snode then
		local gnode = api.uci_get_c("@global[0]", "node")
		if gnode and gnode ~= "" then
			local direct_pick = pick(gnode)
			if direct_pick then return direct_pick end
			snode = api.uci_get_c(gnode)
			if snode and snode[".type"] == "socks" and snode.node then
				local sp = pick(snode.node)
				if sp then return sp end
				snode = api.uci_get_c(snode.node)
			end
		end
	end

	if snode and snode.protocol == "_shunt" then
		if api.get_cache_var("FAILOVER_ACTIVE") == "1" and api.get_cache_var("FAILOVER_SHUNT_NODE") == snode[".name"] then
			local fo_cur = pick(api.get_cache_var("socks_failover"))
			if fo_cur then return fo_cur end
		end
		local c = pick(snode.default_node)
		if c then return c end
		for _, fb in ipairs(to_array(snode.default_fallback_nodes)) do
			c = pick(fb)
			if c then return c end
		end
		local found
		api.uci_foreach_c("simple_shunt_rule", function(r)
			if found or r.enabled == "0" then return end
			found = pick(r.node)
			if not found then
				for _, fb in ipairs(to_array(r.fallback_nodes)) do
					found = pick(fb)
					if found then break end
				end
			end
		end)
		if found then return found end
	end

	local first_norm = api.get_first_normal_node()
	if first_norm then
		local fp = pick(first_norm[".name"])
		if fp then return fp end
	end
	for _, e in ipairs(valid_list) do
		local ep = pick(e[".name"])
		if ep then return ep end
	end
	return wg_fallback
end

function get_effective_default_node(node)
	local val = node and node.default_node or nil
	if val and val ~= "" then
		if val == "_direct" or val == "_blackhole" or api.uci_get_c(val) then
			return val
		end
		for _, fb in ipairs(to_array(node and node.default_fallback_nodes)) do
			if fb ~= "_direct" and fb ~= "_blackhole" and fb ~= "_default" and api.uci_get_c(fb) then
				return fb
			end
		end
	end
	return get_first_proxy_node_id() or "_direct"
end

function to_array(val)
	if not val then return {} end
	if type(val) == "table" then
		local out = {}
		for _, v in ipairs(val) do
			v = api.trim(tostring(v))
			if v ~= "" then out[#out + 1] = v end
		end
		return out
	end
	local s = api.trim(tostring(val))
	if s == "" then return {} end
	local out = {}
	for line in s:gmatch("[^\r\n]+") do
		line = api.trim(line)
		if line ~= "" then out[#out + 1] = line end
	end
	return out
end

function parse_DurationSeconds(input, default_sec)
	local go_str = api.format_go_time(input, nil)
	if not go_str or go_str == "0s" then
		return default_sec or 180
	end
	local sec = 0
	for v, u in go_str:gmatch("(%d+)([hms])") do
		v = tonumber(v) or 0
		if u == "h" then sec = sec + v * 3600
		elseif u == "m" then sec = sec + v * 60
		else sec = sec + v end
	end
	return sec > 0 and sec or (default_sec or 180)
end

-- Normalize rule-set identifier:
-- Returns { kind = "geo"|"remote"|"local", category = "geosite"|"geoip"|nil, name = ..., url = ..., path = ..., format = "binary"|"source" }
function parse_ruleset_spec(base, raw_val, use_direct_dl)
	local v = api.trim(raw_val or "")
	if v == "" or v:sub(1, 1) == "#" then return nil end

	-- Strip optional KWall prefixes rule-set: / rs:
	if v:find("rule-set:", 1, true) == 1 then
		v = v:sub(10)
	elseif v:find("rs:", 1, true) == 1 then
		v = v:sub(4)
	end

	-- Local file
	if v:find("local:", 1, true) == 1 or v:sub(1, 1) == "/" then
		local path = v:find("local:", 1, true) == 1 and v:sub(7) or v
		local fmt = path:match("%.json$") and "source" or "binary"
		local cat = nil
		local lp = path:lower()
		if lp:find("geoip", 1, true) or lp:find("ipcidr", 1, true) or lp:find("/ip/", 1, true) or lp:find("/asn/", 1, true)
			or lp:match("cidr%.srs$") or lp:match("cidr%.json$")
			or lp:match("[/%-_]ip%.srs$") or lp:match("[/%-_]ip%.json$")
			or lp:match("[/%-_]asn%.srs$") or lp:match("[/%-_]asn%.json$") then
			cat = "geoip"
		elseif lp:find("geosite", 1, true) then
			cat = "geosite"
		end
		return {
			kind = "local",
			category = cat,
			path = path,
			format = fmt,
		}
	end

	if v:find("remote:", 1, true) == 1 then
		v = v:sub(8)
	end

	-- Full HTTP(S) URL
	if v:match("^https?://") then
		local clean_lv = v:lower():gsub("[?#].*$", "")
		if clean_lv:match("%.mrs$") then
			return {
				kind = "unsupported_mrs",
				url = v,
			}
		end
		if is_clash_text_ruleset_url(clean_lv) then
			local final_url = use_direct_dl and rewrite_direct_ruleset_url(v) or v
			local sname = clean_lv:match("([^/]+)%.[%w]+$") or "clash_rule"
			return {
				kind = "clash_remote",
				name = sname,
				raw_url = v,
				url = final_url,
				format = "source",
			}
		end
		local fmt = clean_lv:match("%.json$") and "source" or "binary"
		local cat, gname = nil, nil
		if clean_lv:find("/geoip/", 1, true) or clean_lv:find("geoip-", 1, true) then
			cat = "geoip"
			gname = clean_lv:match("/geoip/([^/]+)%.srs$") or clean_lv:match("geoip%-([^/]+)%.srs$")
		elseif clean_lv:find("/geosite/", 1, true) or clean_lv:find("geosite-", 1, true) then
			cat = "geosite"
			gname = clean_lv:match("/geosite/([^/]+)%.srs$") or clean_lv:match("geosite%-([^/]+)%.srs$")
		elseif clean_lv:find("ipcidr", 1, true) or clean_lv:find("/ip/", 1, true) or clean_lv:find("/asn/", 1, true)
			or clean_lv:match("cidr%.srs$") or clean_lv:match("cidr%.json$")
			or clean_lv:match("[/%-_]ip%.srs$") or clean_lv:match("[/%-_]ip%.json$")
			or clean_lv:match("[/%-_]asn%.srs$") or clean_lv:match("[/%-_]asn%.json$") then
			cat = "geoip"
		end
		if gname then
			gname = api.UrlDecode(gname):lower()
		end
		local final_url = use_direct_dl and rewrite_direct_ruleset_url(v) or v
		return {
			kind = "remote",
			category = cat,
			name = gname,
			url = final_url,
			format = fmt,
		}
	end

	-- Identifier: geosite/xxx, geoip/xxx, geosite:xxx, geoip:xxx, or bare xxx
	local cat, name = "geosite", v
	local p1, p2 = v:match("^([%a]+)[/:](.+)$")
	if p1 and (p1:lower() == "geosite" or p1:lower() == "geoip") then
		cat = p1:lower()
		name = p2
	end
	name = api.trim(name):lower()
	if name == "" then return nil end

	local clean_base = ((base and base ~= "" and base ~= "local" and base ~= "auto") and base or OFFICIAL_RULESET_BASE):gsub("/+$", "")
	local encoded_name = name:gsub("@", "%%40")
	local url = clean_base .. "/" .. cat .. "/" .. encoded_name .. ".srs"
	if use_direct_dl then
		url = rewrite_direct_ruleset_url(url)
	end

	return {
		kind = "remote",
		category = cat,
		name = name,
		url = url,
		format = "binary",
	}
end

-- Summarize a simple_shunt_rule section for table display
function summarize_rule(r)
	local parts = {}
	local rs = to_array(r.rule_sets)
	local rsu = to_array(r.rule_set_urls)
	local total_rs = #rs + #rsu
	if total_rs > 0 then
		local preview = {}
		for i = 1, math.min(3, #rs) do
			preview[#preview + 1] = rs[i]:gsub("^geosite/", ""):gsub("^geoip/", "ip:")
		end
		if #preview < 3 then
			for i = 1, math.min(3 - #preview, #rsu) do
				local s = rsu[i]:match("([^/]+)%.srs$") or rsu[i]:gsub("^geosite[/:]", "")
				preview[#preview + 1] = s
			end
		end
		local txt = table.concat(preview, ", ")
		if total_rs > #preview then
			txt = txt .. " (+" .. (total_rs - #preview) .. ")"
		end
		parts[#parts + 1] = txt
	end

	local doms = 0
	for _, d in ipairs(to_array(r.domains)) do
		if d:sub(1, 1) ~= "#" then doms = doms + 1 end
	end
	if doms > 0 then
		parts[#parts + 1] = api.i18n.translate("Domain") .. ":" .. doms
	end

	local ips = 0
	for _, ip in ipairs(to_array(r.ip_cidrs)) do
		if ip:sub(1, 1) ~= "#" then ips = ips + 1 end
	end
	if ips > 0 then
		parts[#parts + 1] = "IP:" .. ips
	end

	local srcs = 0
	for _, s_item in ipairs(to_array(r.sources)) do
		for tok in s_item:gmatch("%S+") do
			if tok:sub(1, 1) ~= "#" then srcs = srcs + 1 end
		end
	end
	if srcs > 0 then
		parts[#parts + 1] = api.i18n.translate("Source") .. ":" .. srcs
	end

	if r.inbound and r.inbound ~= "" then
		local inb_str = type(r.inbound) == "table" and table.concat(r.inbound, ",") or tostring(r.inbound):gsub("%s+", ",")
		if inb_str ~= "" then
			parts[#parts + 1] = "IN:" .. inb_str:upper()
		end
	end
	if r.protocol and r.protocol ~= "" then
		local proto_str = type(r.protocol) == "table" and table.concat(r.protocol, ",") or tostring(r.protocol):gsub("%s+", ",")
		parts[#parts + 1] = proto_str:upper()
	end
	if r.network and r.network ~= "" and r.network ~= "tcp,udp" then
		parts[#parts + 1] = tostring(r.network):upper()
	end
	if r.port and api.trim(r.port) ~= "" then
		parts[#parts + 1] = api.i18n.translate("Port") .. ":" .. api.trim(r.port)
	end
	if r.proxy_tag and r.proxy_tag ~= "" then
		local psec = api.uci_get_c(r.proxy_tag)
		local pname = psec and (psec.remarks or r.proxy_tag) or r.proxy_tag
		parts[#parts + 1] = api.i18n.translate("Preproxy") .. ":" .. pname
	end
	if r.invert == "1" then
		parts[#parts + 1] = "!" .. api.i18n.translate("Invert")
	end

	if #parts == 0 then
		return "-"
	end
	return table.concat(parts, " | ")
end

-- Compatibility iterator for external DNS helpers (ChinaDNS-NG) when simple_takeover == "0"
function foreach_shunt_compat(node_t, callback)
	local eff_def = get_effective_default_node(node_t)
	node_t["default_node"] = eff_def
	api.uci_foreach_c("simple_shunt_rule", function(r)
		if r.enabled == "0" or r.invert == "1" then return end
		if #to_array(r.sources) > 0 then return end
		if r.inbound and r.inbound ~= "" and (type(r.inbound) ~= "table" or #r.inbound > 0) then return end
		if r.protocol and r.protocol ~= "" and (type(r.protocol) ~= "table" or #r.protocol > 0) then return end
		if r.network and r.network ~= "" and r.network ~= "tcp,udp" then return end
		if r.port and api.trim(r.port) ~= "" then return end
		local target_node = r.node
		if not target_node or target_node == "" then return end
		if target_node == "_default" then
			target_node = eff_def
		elseif api.is_dynamic_shunt_target(target_node) then
			local dcands = api.get_dynamic_shunt_candidates(target_node, r.auto_keyword, 1)
			target_node = (dcands and dcands[1]) or eff_def
		end

		-- If primary node was deleted, promote first valid fallback or mark blackhole
		if target_node ~= "_direct" and target_node ~= "_blackhole" then
			local nsec = api.uci_get_c(target_node)
			if not nsec then
				local promoted = nil
				for _, fb in ipairs(to_array(r.fallback_nodes)) do
					if api.uci_get_c(fb) then
						promoted = fb
						break
					end
				end
				target_node = promoted or "_blackhole"
			end
		end

		local dom_lines = {}
		for _, ident in ipairs(to_array(r.rule_sets)) do
			local cat, name = ident:match("^([%a]+)/(.+)$")
			if cat == "geosite" and name then
				dom_lines[#dom_lines + 1] = "geosite:" .. name
			end
		end
		for _, u in ipairs(to_array(r.rule_set_urls)) do
			local spec = parse_ruleset_spec("local", u)
			if spec and spec.category == "geosite" and spec.name then
				dom_lines[#dom_lines + 1] = "geosite:" .. spec.name
			end
		end
		for _, d in ipairs(to_array(r.domains)) do
			if d:sub(1, 1) ~= "#" then
				if d:find("^geosite[/:]") then
					dom_lines[#dom_lines + 1] = "geosite:" .. d:sub(9)
				elseif d:find("^rule%-set:") or d:find("^rs:") then
					local spec = parse_ruleset_spec("local", d)
					if spec and spec.category == "geosite" and spec.name then
						dom_lines[#dom_lines + 1] = "geosite:" .. spec.name
					end
				elseif d:find("^full:") or d:find("^domain:") or d:find("^regexp:") then
					dom_lines[#dom_lines + 1] = d
				elseif d:find("^keyword:") then
					-- ChinaDNS-NG group-dnl supports domain suffixes only; skip keyword tokens to avoid false TLD matches
				else
					dom_lines[#dom_lines + 1] = "domain:" .. d
				end
			end
		end

		local sid = r[".name"]
		node_t[sid] = target_node
		callback({
			[".name"] = sid,
			remarks = r.remarks or sid,
			domain_list = table.concat(dom_lines, "\n"),
		})
	end)
end

-- Parse inbound tags ("tproxy", "socks")
local function collect_inbounds(raw_inbound)
	local has_spec, want_tproxy, want_socks = false, false, false
	if raw_inbound and raw_inbound ~= "" then
		local s = type(raw_inbound) == "table" and table.concat(raw_inbound, " ") or tostring(raw_inbound)
		for tok in s:gmatch("%S+") do
			local low = tok:lower()
			if low == "tproxy" then
				has_spec = true
				want_tproxy = true
			elseif low == "socks" then
				has_spec = true
				want_socks = true
			end
		end
	end
	return {
		has_spec = has_spec,
		want_tproxy = want_tproxy,
		want_socks = want_socks,
	}
end

-- Parse domain entries into categorized arrays (including inline geosite: and rule-set: lines)
local function collect_domains(raw_domains)
	local exact, suffix, keyword, regex, rulesets = {}, {}, {}, {}, {}
	for _, line in ipairs(to_array(raw_domains)) do
		if line ~= "" and line:sub(1, 1) ~= "#" then
			if line:find("^geosite[/:]") then
				local gname = api.trim(line:sub(9))
				if gname ~= "" then
					rulesets[#rulesets + 1] = "geosite/" .. gname
				end
			elseif line:find("rule-set:", 1, true) == 1 or line:find("rs:", 1, true) == 1 then
				rulesets[#rulesets + 1] = line
			elseif line:find("full:", 1, true) == 1 then
				local d = api.trim(line:sub(6))
				if d ~= "" then exact[#exact + 1] = d end
			elseif line:find("domain:", 1, true) == 1 then
				local d = api.trim(line:sub(8)):gsub("^%.+", "")
				if d ~= "" then suffix[#suffix + 1] = d end
			elseif line:find("keyword:", 1, true) == 1 then
				local d = api.trim(line:sub(9))
				if d ~= "" then keyword[#keyword + 1] = d end
			elseif line:find("regexp:", 1, true) == 1 then
				local d = api.trim(line:sub(8))
				if d ~= "" then regex[#regex + 1] = d end
			else
				local d = api.get_std_domain(line)
				if d ~= "" then suffix[#suffix + 1] = d end
			end
		end
	end
	return {
		exact = exact,
		suffix = suffix,
		keyword = keyword,
		regex = regex,
		rulesets = rulesets,
	}
end

-- Parse IP/CIDR entries (including inline geoip: and rule-set: lines)
local function collect_ips(raw_ips)
	local cidrs, rulesets = {}, {}
	local is_private = false
	for _, line in ipairs(to_array(raw_ips)) do
		if line ~= "" and line:sub(1, 1) ~= "#" then
			if line == "geoip:private" or line == "geoip/private" then
				is_private = true
			elseif line:find("^geoip[/:]") then
				local code = api.trim(line:sub(7))
				if code ~= "" then
					rulesets[#rulesets + 1] = "geoip/" .. code
				end
			elseif line:find("rule-set:", 1, true) == 1 or line:find("rs:", 1, true) == 1 then
				rulesets[#rulesets + 1] = line
			else
				cidrs[#cidrs + 1] = line
			end
		end
	end
	return {
		cidrs = cidrs,
		is_private = is_private,
		rulesets = rulesets,
	}
end

-- Parse port specifications ("443", "80,443,1000:2000") into normalized [lo, hi] intervals
local function parse_port_intervals(spec)
	if not spec then return nil end
	spec = api.trim(tostring(spec))
	if spec == "" or spec == "disable" then return nil end
	local ivs = {}
	for item in spec:gsub("%s+", ""):gmatch("[^,]+") do
		local p_num = tonumber(item)
		if p_num and p_num >= 1 and p_num <= 65535 then
			p_num = math.floor(p_num)
			ivs[#ivs + 1] = { p_num, p_num }
		else
			local a, b = item:match("^(%d+)[:%-](%d+)$")
			a, b = tonumber(a), tonumber(b)
			if a and b and a >= 1 and b <= 65535 and a <= b then
				ivs[#ivs + 1] = { a, b }
			end
		end
	end
	return #ivs > 0 and ivs or nil
end

local function intersect_port_intervals(row_ivs, drop_ivs)
	if not drop_ivs then return nil end
	if not row_ivs then return drop_ivs end
	local out = {}
	for _, r in ipairs(row_ivs) do
		for _, d in ipairs(drop_ivs) do
			local lo = math.max(r[1], d[1])
			local hi = math.min(r[2], d[2])
			if lo <= hi then
				out[#out + 1] = { lo, hi }
			end
		end
	end
	return #out > 0 and out or nil
end

local function intervals_to_singbox(ivs)
	if not ivs then return nil, nil end
	local ports, ranges = {}, {}
	for _, iv in ipairs(ivs) do
		if iv[1] == iv[2] then
			ports[#ports + 1] = iv[1]
		else
			ranges[#ranges + 1] = iv[1] .. ":" .. iv[2]
		end
	end
	return (#ports > 0 and ports or nil), (#ranges > 0 and ranges or nil)
end


local function is_ip_or_cidr(tok)
	if not tok or tok == "" then return false end
	if datatypes.ip4addr(tok) or datatypes.ip6addr(tok) then
		return true
	end
	if datatypes.ipmask4 and (datatypes.ipmask4(tok) or datatypes.ipmask6(tok)) then
		return true
	end
	local ip_part, mask_part = tok:match("^([^/]+)/(%d+)$")
	if not ip_part then return false end
	local m = tonumber(mask_part)
	if datatypes.ip4addr(ip_part) then
		return m ~= nil and m >= 0 and m <= 32
	elseif datatypes.ip6addr(ip_part) then
		return m ~= nil and m >= 0 and m <= 128
	end
	return false
end

-- Parse LAN source devices / addresses (MAC, Hostname, IPv4/IPv6 CIDR, geoip:private)
local function collect_sources(raw_sources, allow_neighbor)
	local macs, hostnames, cidrs = {}, {}, {}
	local is_private = false
	local had_mac = false
	local had_hostname = false
	for _, entry in ipairs(to_array(raw_sources)) do
		for token in entry:gmatch("%S+") do
			token = api.trim(token)
			if token ~= "" and token:sub(1, 1) ~= "#" then
				if token == "geoip:private" or token == "geoip/private" then
					is_private = true
				elseif datatypes.macaddr(token) then
					had_mac = true
					if allow_neighbor then
						macs[#macs + 1] = token:lower()
					end
				elseif is_ip_or_cidr(token) then
					cidrs[#cidrs + 1] = token
				elseif datatypes.hostname(token) then
					had_hostname = true
					if allow_neighbor then
						hostnames[#hostnames + 1] = token:lower()
					end
				end
			end
		end
	end
	return {
		macs = macs,
		hostnames = hostnames,
		cidrs = cidrs,
		is_private = is_private,
		had_mac = had_mac,
		had_hostname = had_hostname,
		has_any = (#macs > 0) or (#hostnames > 0) or (#cidrs > 0) or is_private,
	}
end

-- Build Sing-Box configuration structures for Simple Shunt
function build_singbox_simple(ctx)
	local node = ctx.node
	local flag = ctx.flag
	local outbounds = ctx.outbounds
	local rules = ctx.rules
	local dns_domain_rules = ctx.dns_domain_rules
	local add_rule_set = ctx.add_rule_set
	local get_node_by_id = ctx.get_node_by_id
	local gen_outbound_get_tag = ctx.gen_outbound_get_tag
	local singbox_settings = ctx.singbox_settings or {}

	local inner_fakedns = api.is_fakedns_enabled(node)
	local base = api.trim(node.ruleset_url_base or DEFAULT_RULESET_BASE)
	if base == "" or base == "local" or base == "auto" then base = OFFICIAL_RULESET_BASE end
	local update_interval = api.trim(node.ruleset_update_interval or DEFAULT_UPDATE_INTERVAL)
	if not update_interval:match("^%d+[smhd]$") then
		update_interval = DEFAULT_UPDATE_INTERVAL
	end

	local is_returnhome = api.is_returnhome_mode()
	local health_url = api.get_probe_url()
	local interval_sec = parse_DurationSeconds(node.health_check_interval, 180)
	if interval_sec < 10 then interval_sec = 10 end
	local health_interval = api.format_go_time(tostring(interval_sec) .. "s", DEFAULT_HEALTH_INTERVAL)
	local idle_sec = math.max(1800, interval_sec * 2)
	local idle_timeout = api.format_go_time(tostring(idle_sec) .. "s", "30m")

	local raw_tol = tonumber(node.failback_tolerance)
	local has_custom_tol = (raw_tol ~= nil and raw_tol >= 1 and raw_tol <= 30000)
	local tolerance = has_custom_tol and math.floor(raw_tol) or DEFAULT_FAILBACK_TOLERANCE
	local dyn_tolerance = (has_custom_tol and tolerance < DEFAULT_FAILBACK_TOLERANCE) and tolerance or DEFAULT_DYNAMIC_POOL_TOLERANCE

	local member_tag_cache = {}
	local group_tag_cache = {}
	local group_count = 0
	local route_proxy_tags = {}

	local function track_proxy_tag(tag)
		if tag and tag ~= "direct" and tag ~= "block" and tag ~= "default" then
			for _, t in ipairs(route_proxy_tags) do
				if t == tag then return tag end
			end
			route_proxy_tags[#route_proxy_tags + 1] = tag
		end
		return tag
	end

	local function ensure_node_tag(nid, preproxy_id)
		if not nid or nid == "" or nid == "nil" then return nil end
		local ncfg = get_node_by_id(nid)
		if not ncfg then return nil end

		local cache_key = nid .. "|" .. (preproxy_id or "")
		if member_tag_cache[cache_key] then
			return member_tag_cache[cache_key]
		end

		local spoof = api.trim(singbox_settings.tls_spoof or "")
		local fb_delay = api.normalize_fragment_fallback_delay and api.normalize_fragment_fallback_delay(singbox_settings.fragment_fallback_delay) or nil
		if fb_delay == "" then fb_delay = nil end
		local proxy_table = {
			fragment = singbox_settings.fragment == "1",
			record_fragment = singbox_settings.record_fragment == "1",
			fragment_fallback_delay = (singbox_settings.fragment == "1" and fb_delay) or nil,
			tls_spoof = (spoof ~= "") and spoof or nil,
		}
		if preproxy_id and preproxy_id ~= "" and preproxy_id ~= nid and get_node_by_id(preproxy_id) then
			proxy_table.chain_proxy = "2"
			proxy_table.to_node = nid
			local out_tag = gen_outbound_get_tag(flag, preproxy_id, "splp-" .. preproxy_id .. "-" .. nid, proxy_table)
			member_tag_cache[cache_key] = out_tag
			return out_tag
		end

		-- Reuse existing outbound if already generated for same node without preproxy
		for _, ob in ipairs(outbounds) do
			if ob["_id"] == nid and not ob.detour then
				member_tag_cache[cache_key] = ob.tag
				return ob.tag
			end
		end

		local out_tag = gen_outbound_get_tag(flag, nid, "spl-" .. nid, proxy_table)
		member_tag_cache[cache_key] = out_tag
		return out_tag
	end

	local function resolve_row_outbound(rule_label, primary_id, fallback_ids, preproxy_id, is_default_row, auto_kw)
		if not primary_id or primary_id == "" then
			return nil
		end
		if primary_id == "_direct" then
			return "direct"
		elseif primary_id == "_blackhole" then
			return "block"
		elseif is_default_row and ctx.smart_selector_tag and ctx.smart_selector_tag ~= "" then
			return track_proxy_tag(ctx.smart_selector_tag)
		elseif primary_id == "_default" and not is_default_row then
			return "default"
		elseif primary_id == "_ai_sticky" then
			if is_returnhome then
				return is_default_row and "direct" or "default"
			end
			local ai_cache_k = "__ai_sticky__|" .. tostring(preproxy_id or "")
			if group_tag_cache[ai_cache_k] then
				return group_tag_cache[ai_cache_k]
			end
			local ai_ids = api.get_ai_sticky_candidates(8, "sing-box")
			local ai_tags, ai_seen = {}, {}
			for _, aid in ipairs(ai_ids) do
				local atag = ensure_node_tag(aid, preproxy_id)
				if atag and not ai_seen[atag] then
					ai_seen[atag] = true
					ai_tags[#ai_tags + 1] = atag
				end
			end
			if #ai_tags == 0 then
				if not ctx.no_run and ctx.run_in_global then
					api.log(string.format("  - [简洁分流] 规则【%s】未检出非港/澳/陆节点，自动回退至默认出站", rule_label))
				end
				return is_default_row and nil or "default"
			elseif #ai_tags == 1 then
				group_tag_cache[ai_cache_k] = ai_tags[1]
				return track_proxy_tag(ai_tags[1])
			end
			local ai_grp = (preproxy_id and preproxy_id ~= "") and ("spl-ai-sticky-" .. preproxy_id) or "spl-ai-sticky"
			group_tag_cache[ai_cache_k] = ai_grp
			table.insert(outbounds, {
				type = "urltest",
				tag = ai_grp,
				outbounds = ai_tags,
				url = AI_STICKY_PROBE_URL,
				interval = health_interval,
				tolerance = 30000,
				idle_timeout = idle_timeout,
				interrupt_exist_connections = false,
			})
			if not ctx.no_run and ctx.run_in_global then
				api.log(string.format("  - [简洁分流] 规则【%s】已启用 AI 纯净粘性选路（候选非港节点 %d 个，防跨区跳 IP）", rule_label, #ai_tags))
			end
			return track_proxy_tag(ai_grp)
		elseif api.is_dynamic_shunt_target(primary_id) then
			if is_returnhome then
				return is_default_row and "direct" or "default"
			end
			local cache_k = "__dyn_" .. primary_id .. "|" .. tostring(auto_kw or "") .. "|" .. tostring(preproxy_id or "")
			if group_tag_cache[cache_k] then
				return group_tag_cache[cache_k]
			end
			local dyn_ids = api.get_dynamic_shunt_candidates(primary_id, auto_kw, 12, "sing-box")
			local dyn_tags, dyn_seen = {}, {}
			for _, did in ipairs(dyn_ids) do
				local dtag = ensure_node_tag(did, preproxy_id)
				if dtag and not dyn_seen[dtag] then
					dyn_seen[dtag] = true
					dyn_tags[#dyn_tags + 1] = dtag
				end
			end
			if #dyn_tags == 0 then
				if not ctx.no_run and ctx.run_in_global then
					api.log(string.format("  - [简洁分流] 规则【%s】动态节点池(%s)暂无匹配节点，自动平滑回退至默认出站", rule_label, primary_id))
				end
				return is_default_row and nil or "default"
			elseif #dyn_tags == 1 then
				group_tag_cache[cache_k] = dyn_tags[1]
				return track_proxy_tag(dyn_tags[1])
			end
			group_count = group_count + 1
			local dyn_grp = (primary_id ~= "_auto_keyword" and not preproxy_id)
				and ("spl-" .. primary_id:gsub("^_", ""):gsub("_", "-"))
				or ("spl-dyn-" .. group_count)
			-- Prevent duplicate tag if another rule shares the same region tag
			for _, ob in ipairs(outbounds) do
				if ob.tag == dyn_grp then
					group_tag_cache[cache_k] = dyn_grp
					return track_proxy_tag(dyn_grp)
				end
			end
			group_tag_cache[cache_k] = dyn_grp
			table.insert(outbounds, {
				type = "urltest",
				tag = dyn_grp,
				outbounds = dyn_tags,
				url = health_url,
				interval = health_interval,
				tolerance = dyn_tolerance,
				idle_timeout = idle_timeout,
				interrupt_exist_connections = false,
			})
			if not ctx.no_run and ctx.run_in_global then
				api.log(string.format("  - [简洁分流] 规则【%s】已启用动态节点池(%s，自动归集候选 %d 个)", rule_label, primary_id, #dyn_tags))
			end
			return track_proxy_tag(dyn_grp)
		end

		local valid_tags = {}
		local seen_tags = {}

		local p_tag = ensure_node_tag(primary_id, preproxy_id)
		if p_tag then
			valid_tags[#valid_tags + 1] = p_tag
			seen_tags[p_tag] = true
		end

		for _, fb_id in ipairs(fallback_ids or {}) do
			if fb_id ~= primary_id and fb_id ~= "_direct" and fb_id ~= "_blackhole" and fb_id ~= "_default" then
				local fb_tag = ensure_node_tag(fb_id, nil)
				if fb_tag and not seen_tags[fb_tag] then
					valid_tags[#valid_tags + 1] = fb_tag
					seen_tags[fb_tag] = true
				end
			end
		end

		if not p_tag then
			if #valid_tags > 0 then
				if not ctx.no_run and ctx.run_in_global then
					api.log(string.format("  - [简洁分流] 规则【%s】主节点已失效，自动启用后备节点：%s", rule_label, valid_tags[1]))
				end
			else
				if not ctx.no_run and ctx.run_in_global then
					api.log(string.format("  - [简洁分流] 规则【%s】所选节点均不可用，安全阻断该规则流量", rule_label))
				end
				return "block"
			end
		end

		if #valid_tags == 1 then
			return track_proxy_tag(valid_tags[1])
		end

		local sig = table.concat(valid_tags, "|")
		if group_tag_cache[sig] then
			return group_tag_cache[sig]
		end

		group_count = group_count + 1
		local grp_tag = "spl-grp-" .. group_count
		group_tag_cache[sig] = grp_tag
		if api.is_singbox_extended() then
			table.insert(outbounds, {
				type = "fallback",
				tag = grp_tag,
				outbounds = valid_tags,
				blacklist_timeout = "1m",
			})
		else
			table.insert(outbounds, {
				type = "urltest",
				tag = grp_tag,
				outbounds = valid_tags,
				url = health_url,
				interval = health_interval,
				tolerance = tolerance,
				idle_timeout = idle_timeout,
				interrupt_exist_connections = true,
			})
		end
		return track_proxy_tag(grp_tag)
	end

	-- Default outbound & Optional Live Clash API Hot-Switch Selector Pool
	local enable_live_selectors = (ctx.run_in_global and not ctx.no_run and ctx.has_clash_api) and true or false
	local live_shared_tags = {}
	local live_shared_seen = {}
	local function push_live_shared(t)
		if t and t ~= "" and t ~= "direct" and t ~= "block" and t ~= "default" and not live_shared_seen[t] then
			live_shared_seen[t] = true
			live_shared_tags[#live_shared_tags + 1] = t
		end
	end

	local can_warp_wrap = api.is_singbox_extended() and ((api.get_singbox_tags() or ""):find("with_wireguard", 1, true) ~= nil)
	local function wrap_warp_clean_exit(upstream_tag, suffix_key)
		if not can_warp_wrap or not upstream_tag or upstream_tag == "" or upstream_tag == "direct" or upstream_tag == "block" then
			return upstream_tag
		end
		if tostring(upstream_tag):find("^kwl%-warp%-exit%-") or tostring(upstream_tag):find(" -> WARP$") then
			return upstream_tag
		end
		local wtag = "kwl-warp-exit-" .. tostring(suffix_key or upstream_tag):gsub("[^%w_%-]", "_")
		for _, ob in ipairs(outbounds) do
			if ob.tag == wtag then return track_proxy_tag(wtag) end
		end
		table.insert(outbounds, {
			type = "warp",
			tag = wtag,
			mtu = 1280,
			detour = upstream_tag,
			profile = { detour = upstream_tag },
		})
		return track_proxy_tag(wtag)
	end

	local default_node_id = get_effective_default_node(node)
	local raw_default_tag = resolve_row_outbound("Default", default_node_id, to_array(node.default_fallback_nodes), node.default_proxy_tag, true) or "direct"
	if node.default_warp_exit == "1" then
		raw_default_tag = wrap_warp_clean_exit(raw_default_tag, "default")
	end
	if enable_live_selectors then
		push_live_shared(raw_default_tag)
		local seed_nodes = { default_node_id }
		api.uci_foreach_c("simple_shunt_rule", function(r)
			if r.enabled ~= "0" and r.node and r.node ~= "" and not r.node:find("^_") then
				seed_nodes[#seed_nodes + 1] = r.node
			end
		end)
		if not is_returnhome then
			local dyn_keys = { "_ai_sticky" }
			for _, dt in ipairs(api.DYNAMIC_SHUNT_TARGETS or {}) do
				if dt.key ~= "_auto_keyword" then
					dyn_keys[#dyn_keys + 1] = dt.key
				end
			end
			for _, dk in ipairs(dyn_keys) do
				local dt_tag = resolve_row_outbound(dk, dk, nil, nil, false, nil)
				if dt_tag and dt_tag ~= "default" and dt_tag ~= "direct" and dt_tag ~= "block" then
					push_live_shared(dt_tag)
				end
			end
		end
		for _, cid in ipairs(api.get_live_switch_candidates(seed_nodes)) do
			local ctag = ensure_node_tag(cid, nil)
			push_live_shared(ctag)
		end
	end

	local default_outbound_tag = raw_default_tag
	if enable_live_selectors and not ctx.smart_selector_tag and raw_default_tag ~= "direct" and raw_default_tag ~= "block" and #live_shared_tags >= 2 then
		local def_pool = {}
		for _, t in ipairs(live_shared_tags) do def_pool[#def_pool + 1] = t end
		table.insert(outbounds, 1, {
			type = "selector",
			tag = "kwl-spl-def",
			outbounds = def_pool,
			default = raw_default_tag,
			interrupt_exist_connections = false,
		})
		default_outbound_tag = "kwl-spl-def"
		track_proxy_tag(default_outbound_tag)
	end
	local default_fakedns = (inner_fakedns and default_outbound_tag ~= "direct" and default_outbound_tag ~= "block")

	-- Rule-set deduplication & registration
	local remote_rs_tags = {}
	local remote_rs_list = {}
	local rs_counter = 0
	local has_remote_rs = false

	local function register_ruleset(raw_val)
		local spec = parse_ruleset_spec(base, raw_val, false)
		if not spec then return nil, nil end

		if spec.kind == "unsupported_mrs" then
			return nil, nil
		end

		if spec.kind == "clash_remote" then
			local key = "clash:" .. tostring(spec.raw_url or spec.url)
			if remote_rs_tags[key] then
				return remote_rs_tags[key], spec.category
			end
			local c_path, c_cat, c_fmt = ensure_clash_ruleset_cached(spec.raw_url or spec.url, spec.url, ctx.no_run, false)
			if not c_path then return nil, nil end
			rs_counter = rs_counter + 1
			local safe_name = (spec.name or tostring(rs_counter)):gsub("[^%w_%-]", "_")
			local tag = "spl_clash_" .. safe_name .. "_" .. rs_counter
			remote_rs_tags[key] = tag
			add_rule_set({
				type = "local",
				tag = tag,
				format = c_fmt or (c_path:match("%.srs$") and "binary" or "source"),
				path = c_path,
			})
			return tag, c_cat
		end

		if spec.category == "geoip" and spec.name == "private" then
			return "__ip_is_private__", "geoip"
		end

		if spec.kind == "local" then
			rs_counter = rs_counter + 1
			local tag = "spl_local_" .. rs_counter
			add_rule_set({
				type = "local",
				tag = tag,
				format = spec.format,
				path = spec.path,
			})
			return tag, spec.category
		else
			local key = spec.url
			if remote_rs_tags[key] then
				return remote_rs_tags[key], spec.category
			end
			rs_counter = rs_counter + 1
			local seed_path = nil
			if not ctx.no_run and spec.format == "binary" and spec.category and spec.name then
				local cand = "/usr/share/sing-box/" .. spec.category .. "-" .. spec.name .. ".srs"
				if (api.fs.stat(cand, "size") or 0) > 0 then
					seed_path = cand
				end
			end
			local tag = nil
			if not seed_path and (spec.category == "geosite" or spec.category == "geoip")
				and spec.name and spec.name:match("^[%w_%-!]+$") then
				local cand_tag = spec.category .. "/" .. spec.name
				local cand_suffix = "/" .. cand_tag .. "." .. (spec.format == "source" and "json" or "srs")
				if #spec.url > #cand_suffix and spec.url:sub(-#cand_suffix) == cand_suffix then
					local collision = false
					for _, used_tag in pairs(remote_rs_tags) do
						if used_tag == cand_tag then
							collision = true
							break
						end
					end
					if not collision then
						tag = cand_tag
					end
				end
			end
			if not tag then
				local safe_name = (spec.name or tostring(rs_counter)):gsub("[^%w_%-]", "_")
				tag = "spl_" .. (spec.category or "rs") .. "_" .. safe_name .. "_" .. rs_counter
			end
			remote_rs_tags[key] = tag
			has_remote_rs = true
			local rs_entry = {
				type = "remote",
				tag = tag,
				format = spec.format,
				url = spec.url,
				initial_path = seed_path,
				update_interval = update_interval,
			}
			remote_rs_list[#remote_rs_list + 1] = rs_entry
			add_rule_set(rs_entry)
			return tag, spec.category
		end
	end

	local row_idx = 0
	local device_phase_rules = {}
	local device_deferred_rules = {}
	local primary_phase_rules = {}
	local deferred_geoip_rules = {}
	local covered_dns_geosite = {}
	local is_takeover_mode = ((node.simple_takeover or "1") ~= "0")
	local takeover_lists = is_takeover_mode and load_custom_rule_lists(is_returnhome) or nil

	local tcp_drop_ivs = ctx.redir_port and parse_port_intervals(ctx.tcp_proxy_drop_ports) or nil
	local udp_drop_ivs = ctx.redir_port and parse_port_intervals(ctx.udp_proxy_drop_ports) or nil
	local tcp_drop_inb, udp_drop_inb
	if ctx.tun_mode == "tun_full" then
		tcp_drop_inb = { "kwl-tun" }
		udp_drop_inb = { "kwl-tun" }
	elseif ctx.tun_mode == "tun_hybrid" then
		tcp_drop_inb = (ctx.tcp_proxy_way == "tproxy") and { "tproxy" } or { "redirect_tcp" }
		udp_drop_inb = { "kwl-tun" }
	else
		tcp_drop_inb = (ctx.tcp_proxy_way == "tproxy") and { "tproxy" } or { "redirect_tcp" }
		udp_drop_inb = (ctx.tcp_proxy_way == "tproxy") and { "tproxy" } or { "tproxy_udp" }
	end

	local function build_sb_drop_cond(row_net_tbl, row_port_ivs)
		if not tcp_drop_ivs and not udp_drop_ivs then return nil end
		local allow_tcp, allow_udp = true, true
		if row_net_tbl and #row_net_tbl > 0 then
			allow_tcp, allow_udp = false, false
			for _, n in ipairs(row_net_tbl) do
				if n == "tcp" then allow_tcp = true end
				if n == "udp" then allow_udp = true end
			end
		end
		local parts = {}
		if allow_tcp and tcp_drop_ivs then
			local iv = intersect_port_intervals(row_port_ivs, tcp_drop_ivs)
			if iv then
				local p, pr = intervals_to_singbox(iv)
				parts[#parts + 1] = { inbound = tcp_drop_inb, network = { "tcp" }, port = p, port_range = pr }
			end
		end
		if allow_udp and udp_drop_ivs then
			local iv = intersect_port_intervals(row_port_ivs, udp_drop_ivs)
			if iv then
				local p, pr = intervals_to_singbox(iv)
				parts[#parts + 1] = { inbound = udp_drop_inb, network = { "udp" }, port = p, port_range = pr }
			end
		end
		if #parts == 0 then return nil end
		if #parts == 1 then return parts[1] end
		return { type = "logical", mode = "or", rules = parts }
	end

	local function append_phase_route_rule(phase_tbl, conds, src_cond, has_filter, inbound_tags, protocols, network, port_list, port_ranges, row_port_ivs, out_tag, is_invert, is_proxy_target)
		if is_proxy_target == nil then
			is_proxy_target = (out_tag ~= "direct" and out_tag ~= "block")
		end
		if not is_invert and is_proxy_target and (not inbound_tags or api.is_exist(inbound_tags, "tproxy") or api.is_exist(inbound_tags, "redirect_tcp") or api.is_exist(inbound_tags, "tproxy_udp") or api.is_exist(inbound_tags, "kwl-tun")) then
			local drop_cond = build_sb_drop_cond(network, row_port_ivs)
			if drop_cond then
				local drop_parts = {}
				if src_cond then
					drop_parts[#drop_parts + 1] = api.clone(src_cond)
				end
				if protocols then
					drop_parts[#drop_parts + 1] = { protocol = protocols }
				end
				drop_parts[#drop_parts + 1] = drop_cond
				if #conds == 1 then
					drop_parts[#drop_parts + 1] = api.clone(conds[1])
				elseif #conds > 1 then
					drop_parts[#drop_parts + 1] = { type = "logical", mode = "or", rules = api.clone(conds) }
				end
				local drop_rule = (#drop_parts == 1) and drop_parts[1] or {
					type = "logical",
					mode = "and",
					rules = drop_parts,
				}
				drop_rule.action = "reject"
				phase_tbl[#phase_tbl + 1] = drop_rule
			end
		end

		local and_parts = {}
		if src_cond then
			and_parts[#and_parts + 1] = api.clone(src_cond)
		end
		if has_filter then
			and_parts[#and_parts + 1] = {
				inbound = inbound_tags,
				protocol = protocols,
				network = network,
				port = port_list,
				port_range = port_ranges,
			}
		end
		if #conds == 1 then
			and_parts[#and_parts + 1] = api.clone(conds[1])
		elseif #conds > 1 then
			and_parts[#and_parts + 1] = {
				type = "logical",
				mode = "or",
				rules = conds,
			}
		end
		local route_rule
		if #and_parts == 1 then
			route_rule = and_parts[1]
		else
			route_rule = {
				type = "logical",
				mode = "and",
				rules = and_parts,
			}
		end
		if is_invert then
			route_rule.invert = true
		end
		if out_tag == "block" then
			route_rule.action = "reject"
		else
			route_rule.action = "route"
			route_rule.outbound = out_tag
		end
		phase_tbl[#phase_tbl + 1] = route_rule
	end

	local is_sb_ext_neighbor = api.is_singbox_extended()
	local need_neighbor = false
	local lan_Fallback_loaded = false
	local lan_by_mac, lan_by_name = nil, nil
	local function ensure_lan_fallback_maps()
		if lan_Fallback_loaded then return end
		lan_Fallback_loaded = true
		lan_by_name = {}
		local _, by_mac = api.get_lan_devices()
		lan_by_mac = by_mac or {}
		for _, dev in pairs(lan_by_mac) do
			if type(dev) == "table" and dev.name and dev.name ~= "" and dev.ip and dev.ip ~= "" then
				lan_by_name[dev.name:lower()] = dev.ip
			end
		end
	end

	api.uci_foreach_c("simple_shunt_rule", function(r)
		if r.enabled == "0" then return end
		if not r.node or r.node == "" then return end

		local row_label = r.remarks or r[".name"]
		local parsed_srcs = collect_sources(r.sources, is_sb_ext_neighbor)
		if is_sb_ext_neighbor and (#parsed_srcs.macs > 0 or #parsed_srcs.hostnames > 0) then
			need_neighbor = true
		elseif not is_sb_ext_neighbor and (parsed_srcs.had_mac or parsed_srcs.had_hostname) then
			ensure_lan_fallback_maps()
			for _, entry in ipairs(to_array(r.sources)) do
				for token in entry:gmatch("%S+") do
					token = api.trim(token):lower()
					local resolved_ip = nil
					if datatypes.macaddr(token) and lan_by_mac and lan_by_mac[token] then
						resolved_ip = lan_by_mac[token].ip
					elseif datatypes.hostname(token) and lan_by_name and lan_by_name[token] then
						resolved_ip = lan_by_name[token]
					end
					if resolved_ip and is_ip_or_cidr(resolved_ip) then
						local suffix = resolved_ip:find(":", 1, true) and "/128" or "/32"
						parsed_srcs.cidrs[#parsed_srcs.cidrs + 1] = resolved_ip .. suffix
						parsed_srcs.has_any = true
					end
				end
			end
		end
		local src_cond = nil
		if parsed_srcs.has_any then
			local src_parts = {}
			if parsed_srcs.is_private then
				src_parts[#src_parts + 1] = { source_ip_is_private = true }
			end
			if #parsed_srcs.cidrs > 0 then
				src_parts[#src_parts + 1] = { source_ip_cidr = parsed_srcs.cidrs }
			end
			if #parsed_srcs.macs > 0 then
				src_parts[#src_parts + 1] = { source_mac_address = parsed_srcs.macs }
			end
			if #parsed_srcs.hostnames > 0 then
				src_parts[#src_parts + 1] = { source_hostname = parsed_srcs.hostnames }
			end
			src_cond = (#src_parts == 1) and src_parts[1] or {
				type = "logical",
				mode = "or",
				rules = src_parts,
			}
		end

		local out_tag = resolve_row_outbound(row_label, r.node, to_array(r.fallback_nodes), r.proxy_tag, false, r.auto_keyword)
		if not out_tag then return end
		if out_tag == "default" then
			out_tag = default_outbound_tag
		end
		if enable_live_selectors and out_tag ~= "direct" and out_tag ~= "block" and (not r.proxy_tag or r.proxy_tag == "") and #live_shared_tags >= 2 then
			local rule_pool, rseen = {}, {}
			local function push_rp(t)
				if t and t ~= "" and t ~= "direct" and t ~= "block" and t ~= ("kwl-rule-" .. r[".name"]) and not rseen[t] then
					rseen[t] = true
					rule_pool[#rule_pool + 1] = t
				end
			end
			if default_outbound_tag and default_outbound_tag ~= "direct" and default_outbound_tag ~= "block" then
				push_rp(default_outbound_tag)
			end
			push_rp(out_tag)
			for _, t in ipairs(live_shared_tags) do
				push_rp(t)
			end
			if #rule_pool >= 2 then
				local rule_sel_tag = "kwl-rule-" .. r[".name"]
				table.insert(outbounds, {
					type = "selector",
					tag = rule_sel_tag,
					outbounds = rule_pool,
					default = out_tag,
					interrupt_exist_connections = false,
				})
				out_tag = track_proxy_tag(rule_sel_tag)
			end
		end
		if r.warp_exit == "1" and out_tag ~= "direct" and out_tag ~= "block" then
			out_tag = wrap_warp_clean_exit(out_tag, r[".name"])
			if not ctx.no_run and ctx.run_in_global then
				api.log(string.format("  - [简洁分流] 规则【%s】已套用 Cloudflare WARP 洁净落地出口（防送中/防机房封锁）", row_label))
			end
		end
		local route_out_tag = out_tag
		if enable_live_selectors and out_tag ~= "block" and not tostring(out_tag):find("^kwl%-rule%-") then
			local step_sel_tag = "kwl-step:rule:" .. r[".name"]
			table.insert(outbounds, {
				type = "selector",
				tag = step_sel_tag,
				outbounds = { out_tag },
				default = out_tag,
				interrupt_exist_connections = false,
			})
			route_out_tag = step_sel_tag
		end

		local dom_rs_tags = {}
		local geoip_rs_tags = {}
		local dns_rs_tags = {}
		local row_geosite_names = {}
		local ip_is_private = false

		for _, ident in ipairs(to_array(r.rule_sets)) do
			local spec = parse_ruleset_spec("local", ident)
			local tag, cat = register_ruleset(ident)
			if tag == "__ip_is_private__" then
				ip_is_private = true
			elseif tag then
				if cat == "geoip" then
					geoip_rs_tags[#geoip_rs_tags + 1] = tag
				else
					dom_rs_tags[#dom_rs_tags + 1] = tag
					dns_rs_tags[#dns_rs_tags + 1] = tag
					if spec and spec.category == "geosite" and spec.name then
						row_geosite_names[#row_geosite_names + 1] = spec.name
					end
				end
			end
		end

		for _, custom_u in ipairs(to_array(r.rule_set_urls)) do
			local spec = parse_ruleset_spec(base, custom_u, false)
			local tag, cat = register_ruleset(custom_u)
			if tag == "__ip_is_private__" then
				ip_is_private = true
			elseif tag then
				if cat == "geoip" then
					geoip_rs_tags[#geoip_rs_tags + 1] = tag
				else
					dom_rs_tags[#dom_rs_tags + 1] = tag
					-- Only bind explicitly recognized domain rule-sets (geosite) to dns.rules;
					-- arbitrary custom URLs may contain IP-only CIDRs which conflict with query_type in Sing-Box 1.14+.
					if cat == "geosite" then
						dns_rs_tags[#dns_rs_tags + 1] = tag
						if spec and spec.name then
							row_geosite_names[#row_geosite_names + 1] = spec.name
						end
					end
				end
			end
		end

		local parsed_inb = collect_inbounds(r.inbound)
		local inbound_tags = nil
		if parsed_inb.has_spec then
			inbound_tags = {}
			if parsed_inb.want_tproxy and (ctx.redir_port or ctx.tun_mode) then
				if ctx.tun_mode == "tun_full" then
					inbound_tags[#inbound_tags + 1] = "kwl-tun"
				elseif ctx.tun_mode == "tun_hybrid" then
					inbound_tags[#inbound_tags + 1] = (ctx.tcp_proxy_way == "tproxy") and "tproxy" or "redirect_tcp"
					inbound_tags[#inbound_tags + 1] = "kwl-tun"
				elseif ctx.tcp_proxy_way == "tproxy" then
					inbound_tags[#inbound_tags + 1] = "tproxy"
				else
					inbound_tags[#inbound_tags + 1] = "redirect_tcp"
					inbound_tags[#inbound_tags + 1] = "tproxy_udp"
				end
			end
			if parsed_inb.want_socks and ctx.local_socks_port then
				inbound_tags[#inbound_tags + 1] = "socks-in"
			end
			if #inbound_tags == 0 then
				return
			end
		end

		local doms = collect_domains(r.domains)
		local ips = collect_ips(r.ip_cidrs)
		if ips.is_private then ip_is_private = true end

		for _, inline_drs in ipairs(doms.rulesets) do
			local spec = parse_ruleset_spec(base, inline_drs, false)
			local tag, cat = register_ruleset(inline_drs)
			if tag == "__ip_is_private__" then
				ip_is_private = true
			elseif tag then
				if cat == "geoip" then
					geoip_rs_tags[#geoip_rs_tags + 1] = tag
				else
					dom_rs_tags[#dom_rs_tags + 1] = tag
					dns_rs_tags[#dns_rs_tags + 1] = tag
					if spec and spec.category == "geosite" and spec.name then
						row_geosite_names[#row_geosite_names + 1] = spec.name
					end
				end
			end
		end

		for _, inline_irs in ipairs(ips.rulesets) do
			local tag, cat = register_ruleset(inline_irs)
			if tag == "__ip_is_private__" then
				ip_is_private = true
			elseif tag then
				if cat == "geosite" then
					dom_rs_tags[#dom_rs_tags + 1] = tag
					dns_rs_tags[#dns_rs_tags + 1] = tag
				else
					geoip_rs_tags[#geoip_rs_tags + 1] = tag
				end
			end
		end

		local is_invert = (r.invert == "1")
		local has_dom = (#dom_rs_tags > 0) or (#doms.exact > 0) or (#doms.suffix > 0) or (#doms.keyword > 0) or (#doms.regex > 0)
		local primary_conds = {}
		if ip_is_private and not (has_dom and not is_invert) then
			primary_conds[#primary_conds + 1] = { ip_is_private = true }
		end
		if #ips.cidrs > 0 then
			primary_conds[#primary_conds + 1] = { ip_cidr = ips.cidrs }
		end
		if #dom_rs_tags > 0 then
			primary_conds[#primary_conds + 1] = { rule_set = dom_rs_tags }
		end
		if #doms.exact > 0 then
			primary_conds[#primary_conds + 1] = { domain = doms.exact }
		end
		if #doms.suffix > 0 then
			primary_conds[#primary_conds + 1] = { domain_suffix = doms.suffix }
		end
		if #doms.keyword > 0 then
			primary_conds[#primary_conds + 1] = { domain_keyword = doms.keyword }
		end
		if #doms.regex > 0 then
			primary_conds[#primary_conds + 1] = { domain_regex = doms.regex }
		end

		-- Keep inverted rules in a single combined condition (De Morgan's Law); defer coarse GeoIP only on non-inverted mixed rules!
		local deferred_conds = {}
		if ip_is_private and has_dom and not is_invert then
			deferred_conds[#deferred_conds + 1] = { ip_is_private = true }
		end
		if #geoip_rs_tags > 0 then
			if has_dom and not is_invert then
				deferred_conds[#deferred_conds + 1] = { rule_set = geoip_rs_tags }
			else
				primary_conds[#primary_conds + 1] = { rule_set = geoip_rs_tags }
			end
		end

		-- Optional inbound / protocol / network / port filters
		local protocols = nil
		if r.protocol and r.protocol ~= "" then
			protocols = {}
			local p_str = type(r.protocol) == "table" and table.concat(r.protocol, " ") or tostring(r.protocol)
			for w in p_str:gmatch("%S+") do
				protocols[#protocols + 1] = w
				if w == "bittorrent" then
					ctx._has_explicit_bt_rule = true
				end
			end
			if #protocols == 0 then protocols = nil end
		end

		local network = nil
		if r.network and r.network ~= "" and r.network ~= "tcp,udp" then
			network = {}
			for w in tostring(r.network):gmatch("[^,]+") do
				network[#network + 1] = w
			end
		end

		local port_list, port_ranges = nil, nil
		if r.port and api.trim(r.port) ~= "" then
			port_list, port_ranges = {}, {}
			for w in api.trim(r.port):gmatch("[^,]+") do
				w = api.trim(w):gsub("%-", ":")
				local n = tonumber(w)
				if n and n >= 1 and n <= 65535 then
					port_list[#port_list + 1] = n
				elseif w ~= "" then
					port_ranges[#port_ranges + 1] = w
				end
			end
			if #port_list == 0 then port_list = nil end
			if #port_ranges == 0 then port_ranges = nil end
		end

		local has_filter = (inbound_tags ~= nil) or (protocols ~= nil) or (network ~= nil) or (port_list ~= nil) or (port_ranges ~= nil)
		local has_source = (src_cond ~= nil)
		if #primary_conds == 0 and #deferred_conds == 0 and not has_filter and not has_source then
			return
		end

		local row_port_ivs = r.port and parse_port_intervals(r.port) or nil
		local is_proxy_target = (out_tag ~= "direct" and out_tag ~= "block")
		local target_primary_tbl = has_source and device_phase_rules or primary_phase_rules
		local target_deferred_tbl = has_source and device_deferred_rules or deferred_geoip_rules
		row_idx = row_idx + 1
		if #primary_conds > 0 then
			append_phase_route_rule(target_primary_tbl, primary_conds, src_cond, has_filter, inbound_tags, protocols, network, port_list, port_ranges, row_port_ivs, route_out_tag, is_invert, is_proxy_target)
		end
		if #deferred_conds > 0 then
			append_phase_route_rule(target_deferred_tbl, deferred_conds, src_cond, has_filter, inbound_tags, protocols, network, port_list, port_ranges, row_port_ivs, route_out_tag, false, is_proxy_target)
		end
		if #primary_conds == 0 and #deferred_conds == 0 and (has_filter or has_source) then
			append_phase_route_rule(target_primary_tbl, {}, src_cond, has_filter, inbound_tags, protocols, network, port_list, port_ranges, row_port_ivs, route_out_tag, is_invert, is_proxy_target)
			if protocols and api.is_exist(protocols, "bittorrent") and not is_invert then
				append_phase_route_rule(target_primary_tbl, { { domain_suffix = PUBLIC_BT_TRACKER_SUFFIXES } }, src_cond, false, inbound_tags, nil, network, port_list, port_ranges, row_port_ivs, route_out_tag, false, is_proxy_target)
			end
		end

		-- Register ordered DNS rules for domain/geosite conditions (guard device/inbound/network/port-scoped rules against polluting global DNS)
		if not inbound_tags and not protocols and not network and not port_list and not port_ranges and not (has_source and (out_tag == "direct" or out_tag == "block")) then
			local row_fakedns = (not has_source and inner_fakedns and out_tag ~= "direct" and out_tag ~= "block") or nil
			local shunt_tag_base = "spl_dns_" .. row_idx

			if is_invert then
				if has_dom and not has_source and not ip_is_private and #ips.cidrs == 0 and #geoip_rs_tags == 0 then
					table.insert(dns_domain_rules, {
						shunt_tag = shunt_tag_base .. "_inv",
						outboundTag = out_tag,
						fakedns = row_fakedns,
						invert = true,
						rule_set = (#dns_rs_tags > 0) and dns_rs_tags or nil,
						domain = (#doms.exact > 0) and doms.exact or nil,
						domain_suffix = (#doms.suffix > 0) and doms.suffix or nil,
						domain_keyword = (#doms.keyword > 0) and doms.keyword or nil,
						domain_regex = (#doms.regex > 0) and doms.regex or nil,
					})
				end
			else
				local function push_dns_cond(field, arr, suffix_id)
					if arr and #arr > 0 then
						local entry = {
							shunt_tag = shunt_tag_base .. "_" .. suffix_id,
							outboundTag = out_tag,
							fakedns = row_fakedns,
						}
						entry[field] = arr
						table.insert(dns_domain_rules, entry)
					end
				end

				push_dns_cond("rule_set", dns_rs_tags, "rs")
				push_dns_cond("domain", doms.exact, "dom")
				push_dns_cond("domain_suffix", doms.suffix, "sfx")
				push_dns_cond("domain_keyword", doms.keyword, "kw")
				push_dns_cond("domain_regex", doms.regex, "re")
				if not has_source then
					for _, gname in ipairs(row_geosite_names) do
						covered_dns_geosite[gname] = true
					end
				end
			end
		end
	end)



	-- Compile Custom Rule Lists natively in Full Takeover mode:
	-- Route order: 1) block_host/ip -> 2) device policies -> 3) promoted specific proxy_host -> 4) direct_host/ip -> 5) user proxy_host/ip -> 6) general shunt rules -> 7) stock proxy_host/ip -> 8) deferred geoip
	-- DNS order:   1) block_host -> 2) promoted specific proxy_host -> 3) direct_host -> 4) user proxy_host -> 5) shunt rules -> 6) stock proxy_host
	local pre_block_route, pre_promoted_route, pre_direct_route, pre_uproxy_route, post_sproxy_route = {}, {}, {}, {}, {}
	if takeover_lists then
		local scene_sel_added = {}
		local function get_scene_out_tag(step_tag, target_out)
			if not enable_live_selectors or target_out == "block" then
				return target_out
			end
			if not scene_sel_added[step_tag] then
				scene_sel_added[step_tag] = true
				table.insert(outbounds, {
					type = "selector",
					tag = step_tag,
					outbounds = { target_out },
					default = target_out,
					interrupt_exist_connections = false,
				})
			end
			return step_tag
		end

		local function compile_custom_tier(dom_lines, ip_cidrs, out_tag, route_out_tag, dns_bucket, tag_prefix, allow_fakedns)
			local doms = collect_domains(dom_lines)
			local rs_tags = {}
			for _, inline_drs in ipairs(doms.rulesets) do
				local spec = parse_ruleset_spec(base, inline_drs, false)
				local tag, cat = register_ruleset(inline_drs)
				if tag and tag ~= "__ip_is_private__" and cat ~= "geoip" then
					rs_tags[#rs_tags + 1] = tag
					if spec and spec.category == "geosite" and spec.name and out_tag ~= "block" then
						covered_dns_geosite[spec.name] = true
					end
				end
			end
			local conds = {}
			if ip_cidrs and #ip_cidrs > 0 then
				conds[#conds + 1] = { ip_cidr = ip_cidrs }
			end
			if #rs_tags > 0 then
				conds[#conds + 1] = { rule_set = rs_tags }
			end
			if #doms.exact > 0 then
				conds[#conds + 1] = { domain = doms.exact }
			end
			if #doms.suffix > 0 then
				conds[#conds + 1] = { domain_suffix = doms.suffix }
			end
			if #doms.keyword > 0 then
				conds[#conds + 1] = { domain_keyword = doms.keyword }
			end
			if #doms.regex > 0 then
				conds[#conds + 1] = { domain_regex = doms.regex }
			end
			local out_rules = {}
			if #conds > 0 then
				local is_proxy_t = (out_tag ~= "direct" and out_tag ~= "block")
				append_phase_route_rule(out_rules, conds, nil, false, nil, nil, nil, nil, nil, nil, route_out_tag, false, is_proxy_t)
			end
			if dns_bucket then
				local use_fake = (allow_fakedns and out_tag ~= "direct" and out_tag ~= "block") and true or nil
				local function push_d(field, arr, sfx)
					if arr and #arr > 0 then
						local e = {
							shunt_tag = tag_prefix .. "_" .. sfx,
							outboundTag = out_tag,
							fakedns = use_fake,
						}
						e[field] = api.clone(arr)
						dns_bucket[#dns_bucket + 1] = e
					end
				end
				push_d("rule_set", rs_tags, "rs")
				push_d("domain", doms.exact, "dom")
				push_d("domain_suffix", doms.suffix, "sfx")
				push_d("domain_keyword", doms.keyword, "kw")
				push_d("domain_regex", doms.regex, "re")
			end
			return out_rules
		end

		local pre_dns_rules = {}
		local post_dns_rules = {}
		local has_proxy_def = (default_outbound_tag and default_outbound_tag ~= "direct" and default_outbound_tag ~= "block")

		if takeover_lists.has_block then
			pre_block_route = compile_custom_tier(takeover_lists.block_domains, takeover_lists.block_ips, "block", "block", pre_dns_rules, "spl_cl_blk", false)
		end
		if takeover_lists.has_promoted_proxy and has_proxy_def then
			local p_out = get_scene_out_tag("kwl-step:scene:proxy_list", default_outbound_tag)
			pre_promoted_route = compile_custom_tier(takeover_lists.promoted_proxy_domains, nil, default_outbound_tag, p_out, pre_dns_rules, "spl_cl_ppx", default_fakedns)
		end
		if takeover_lists.has_direct then
			local d_out = get_scene_out_tag("kwl-step:scene:direct_list", "direct")
			pre_direct_route = compile_custom_tier(takeover_lists.direct_domains, takeover_lists.direct_ips, "direct", d_out, pre_dns_rules, "spl_cl_dir", false)
		end
		if takeover_lists.has_user_proxy and has_proxy_def then
			local p_out = get_scene_out_tag("kwl-step:scene:proxy_list", default_outbound_tag)
			pre_uproxy_route = compile_custom_tier(takeover_lists.user_proxy_domains, takeover_lists.user_proxy_ips, default_outbound_tag, p_out, pre_dns_rules, "spl_cl_upx", default_fakedns)
		end
		if takeover_lists.has_stock_proxy and not is_returnhome and has_proxy_def then
			local p_out = get_scene_out_tag("kwl-step:scene:proxy_list", default_outbound_tag)
			post_sproxy_route = compile_custom_tier(takeover_lists.stock_proxy_domains, takeover_lists.stock_proxy_ips, default_outbound_tag, p_out, post_dns_rules, "spl_cl_spx", default_fakedns)
		end

		if #pre_dns_rules > 0 then
			local merged_dns = {}
			for _, dr in ipairs(pre_dns_rules) do merged_dns[#merged_dns + 1] = dr end
			for _, dr in ipairs(dns_domain_rules) do merged_dns[#merged_dns + 1] = dr end
			for _, dr in ipairs(post_dns_rules) do merged_dns[#merged_dns + 1] = dr end
			for i = #dns_domain_rules, 1, -1 do dns_domain_rules[i] = nil end
			for i, dr in ipairs(merged_dns) do dns_domain_rules[i] = dr end
		elseif #post_dns_rules > 0 then
			for _, dr in ipairs(post_dns_rules) do
				dns_domain_rules[#dns_domain_rules + 1] = dr
			end
		end
	end

	for _, r0 in ipairs(pre_block_route) do table.insert(rules, r0) end

	-- Prevent overseas pages from harvesting real China WAN IPv4 via domestic public STUN (3478/5349) while keeping WebRTC calls intact
	if not is_returnhome and (api.uci_get_c("@global_forwarding[0]", "webrtc_leak_guard") or "1") == "1"
		and default_outbound_tag and default_outbound_tag ~= "direct" and default_outbound_tag ~= "block" then
		local webrtc_out_tag = default_outbound_tag
		if enable_live_selectors then
			table.insert(outbounds, {
				type = "selector",
				tag = "kwl-step:scene:webrtc",
				outbounds = { default_outbound_tag },
				default = default_outbound_tag,
				interrupt_exist_connections = false,
			})
			webrtc_out_tag = "kwl-step:scene:webrtc"
		end
		table.insert(rules, {
			network = { "udp" },
			port = { 3478, 5349 },
			action = "route",
			outbound = webrtc_out_tag,
		})
	end
	for _, dr0 in ipairs(device_phase_rules) do table.insert(rules, dr0) end
	for _, ddr0 in ipairs(device_deferred_rules) do table.insert(rules, ddr0) end
	for _, rp0 in ipairs(pre_promoted_route) do table.insert(rules, rp0) end
	for _, rd0 in ipairs(pre_direct_route) do table.insert(rules, rd0) end
	for _, ru0 in ipairs(pre_uproxy_route) do table.insert(rules, ru0) end
	for _, pr in ipairs(primary_phase_rules) do table.insert(rules, pr) end
	for _, rs0 in ipairs(post_sproxy_route) do table.insert(rules, rs0) end
	for _, dr in ipairs(deferred_geoip_rules) do table.insert(rules, dr) end

	-- Built-in zero-config BitTorrent / Tracker anti-ban protection when no explicit bittorrent rule row was defined
	if not ctx._has_explicit_bt_rule and not is_returnhome and default_outbound_tag ~= "direct" and default_outbound_tag ~= "block" then
		table.insert(rules, {
			protocol = { "bittorrent" },
			action = "route",
			outbound = "direct",
		})
		table.insert(rules, {
			domain_suffix = PUBLIC_BT_TRACKER_SUFFIXES,
			action = "route",
			outbound = "direct",
		})
	end

	-- Reject QUIC or UDP/443 traffic when sniffing did not resolve a domain.
	-- Placed after user domain/IP/GeoIP shunt rules and before final fallback so un-sniffed QUIC falls back to TCP/TLS.
	table.insert(rules, {
		type = "logical",
		mode = "and",
		rules = {
			{
				type = "logical",
				mode = "or",
				rules = {
					{ network = { "udp" }, port = { 443 } },
					{ protocol = { "quic" } }
				}
			},
			{
				domain_regex = { ".+" },
				invert = true
			}
		},
		action = "reject"
	})

	local final_outbound_tag = is_returnhome and "direct" or default_outbound_tag
	local final_fakedns = (not is_returnhome) and default_fakedns or false

	if final_outbound_tag ~= "direct" and final_outbound_tag ~= "block" then
		local final_drop = build_sb_drop_cond(nil, nil)
		if final_drop then
			final_drop.action = "reject"
			table.insert(rules, final_drop)
		end
	end

	-- Domestic DNS & Route fallback (Outbound mode only): automatically follows Mainland IP Acceleration / routing preset when default outbound is a proxy
	local cn_dns_eval_rs_tag = nil
	if is_cn_dns_fallback_enabled(node) and final_outbound_tag ~= "direct" and final_outbound_tag ~= "block" then
		local cn_rs = {}
		if not covered_dns_geosite["geolocation-cn"] then
			local t1 = register_ruleset("geosite/geolocation-cn")
			if t1 then cn_rs[#cn_rs + 1] = t1 end
		end
		if not covered_dns_geosite["cn"] then
			local t2 = register_ruleset("geosite/cn")
			if t2 and t2 ~= cn_rs[1] then cn_rs[#cn_rs + 1] = t2 end
		end
		if #cn_rs > 0 then
			table.insert(dns_domain_rules, {
				shunt_tag = "spl_dns_cn_fallback",
				outboundTag = "direct",
				rule_set = cn_rs,
			})
		end
		cn_dns_eval_rs_tag = register_ruleset("geoip/cn")
		if cn_dns_eval_rs_tag then
			local chn_fb_out = "direct"
			if enable_live_selectors then
				table.insert(outbounds, {
					type = "selector",
					tag = "kwl-step:scene:chn_fallback",
					outbounds = { "direct" },
					default = "direct",
					interrupt_exist_connections = false,
				})
				chn_fb_out = "kwl-step:scene:chn_fallback"
			end
			if #cn_rs > 0 then
				table.insert(rules, {
					rule_set = cn_rs,
					action = "route",
					outbound = chn_fb_out,
				})
			end
			table.insert(rules, {
				rule_set = { cn_dns_eval_rs_tag },
				action = "route",
				outbound = chn_fb_out,
			})
		end
	end

	-- Automatically route remote rule sets via overseas proxy in Outbound mode, or fetch directly in Return-to-China mode
	local download_detour_tag = nil
	if has_remote_rs then
		if is_returnhome then
			download_detour_tag = "direct"
		elseif default_outbound_tag and default_outbound_tag ~= "direct" and default_outbound_tag ~= "block" then
			download_detour_tag = default_outbound_tag
		elseif #route_proxy_tags > 0 then
			download_detour_tag = route_proxy_tags[1]
		end
		local is_direct_dl = (not download_detour_tag or download_detour_tag == "direct")
		for _, rs_entry in ipairs(remote_rs_list) do
			if is_direct_dl and not is_returnhome and rs_entry.url then
				rs_entry.url = rewrite_direct_ruleset_url(rs_entry.url)
			end
			rs_entry.http_client = is_direct_dl and "direct_http_client" or "remote_http_client"
		end
	end

	return {
		default_outbound_tag = final_outbound_tag,
		default_fakedns = final_fakedns,
		download_detour_tag = is_returnhome and "direct" or ((download_detour_tag ~= "direct") and download_detour_tag or nil),
		has_remote_rs = has_remote_rs,
		cn_dns_eval_rs_tag = cn_dns_eval_rs_tag,
		need_neighbor = need_neighbor,
	}
end


-- Migrate user-added lines from legacy /etc/kwall/rules/{block,direct,proxy}_{host,ip} into Simple Shunt top-priority rules
function migrate_custom_lists_to_simple_shunt(custom_uci)
	ensure_user_rule_files_migrated(false)
	local uci = custom_uci or api.uci
	local cfg = api.c_config
	local udir = string.format("/etc/%s/rules", cfg)

	local specs = {
		{ rid = "spl_pin_block",  rmk = "固定屏蔽", node = "_blackhole", dom_fn = "block_host",  ip_fn = "block_ip"  },
		{ rid = "spl_pin_direct", rmk = "固定直连", node = "_direct",    dom_fn = "direct_host", ip_fn = "direct_ip" },
		{ rid = "spl_pin_proxy",  rmk = "固定代理", node = "_default",   dom_fn = "proxy_host",  ip_fn = "proxy_ip"  },
	}

	local function read_clean_tokens(fn, is_ip)
		local out = {}
		local fp = udir .. "/" .. fn
		if not api.fs.access(fp) then return out, fp end
		local raw = strip_builtin_custom_rule_lines(fn, api.fs.readfile(fp) or "")
		for line in tostring(raw):gmatch("[^\r\n]+") do
			if is_ip then
				local cidr = canon_ip_rule_token(line)
				if cidr and cidr ~= "" then out[#out + 1] = cidr end
			else
				local tok = canon_domain_rule_token(line)
				if tok and tok ~= "" then out[#out + 1] = tok end
			end
		end
		return out, fp
	end

	local any_uci_changed = false
	local files_to_clear = {}
	local created_top_rids = {}

	for _, sp in ipairs(specs) do
		local doms, dom_fp = read_clean_tokens(sp.dom_fn, false)
		local ips, ip_fp = read_clean_tokens(sp.ip_fn, true)
		if #doms > 0 or #ips > 0 then
			local existed = (uci:get_all(cfg, sp.rid) ~= nil)
			if not existed then
				uci:section(cfg, "simple_shunt_rule", sp.rid)
				uci:set(cfg, sp.rid, "enabled", "1")
				uci:set(cfg, sp.rid, "remarks", sp.rmk)
				uci:set(cfg, sp.rid, "node", sp.node)
				created_top_rids[#created_top_rids + 1] = sp.rid
				any_uci_changed = true
			end
			if #doms > 0 then
				local cur = to_array(uci:get(cfg, sp.rid, "domains"))
				local seen = {}
				for _, v in ipairs(cur) do seen[api.trim(tostring(v)):lower()] = true end
				local added = false
				for _, d in ipairs(doms) do
					local k = d:lower()
					if not seen[k] then
						seen[k] = true
						cur[#cur + 1] = d
						added = true
					end
				end
				if added then
					uci:set_list(cfg, sp.rid, "domains", cur)
					any_uci_changed = true
				end
				files_to_clear[#files_to_clear + 1] = dom_fp
			end
			if #ips > 0 then
				local cur = to_array(uci:get(cfg, sp.rid, "ip_cidrs"))
				local seen = {}
				for _, v in ipairs(cur) do seen[api.trim(tostring(v)):lower()] = true end
				local added = false
				for _, ip in ipairs(ips) do
					local k = ip:lower()
					if not seen[k] then
						seen[k] = true
						cur[#cur + 1] = ip
						added = true
					end
				end
				if added then
					uci:set_list(cfg, sp.rid, "ip_cidrs", cur)
					any_uci_changed = true
				end
				files_to_clear[#files_to_clear + 1] = ip_fp
			end
		end
	end

	if any_uci_changed then
		api.uci_save(uci, cfg, true, false)
		if #created_top_rids > 0 then
			local anchor = 0
			uci:foreach(cfg, "simple_shunt_rule", function(r)
				local rid = r[".name"] or ""
				if rid:find("^spl_dev_") or rid:find("^spl_dd_") then
					anchor = (tonumber(r[".index"]) or anchor) + 1
				end
			end)
			for idx = #created_top_rids, 1, -1 do
				pcall(api.sh_uci_reorder, cfg, created_top_rids[idx], anchor, true)
			end
			pcall(function() uci:load(cfg) end)
		end
	end

	for _, fp in ipairs(files_to_clear) do
		api.fs.writefile(fp, "")
	end
	return any_uci_changed
end

PIN_LIST_SPECS = {
	{ key = "block",  rid = "spl_pin_block",  default_rmk = "Pinned Block",  node = "_blackhole", global_flag = "use_block_list"  },
	{ key = "direct", rid = "spl_pin_direct", default_rmk = "Pinned Direct", node = "_direct",    global_flag = "use_direct_list" },
	{ key = "proxy",  rid = "spl_pin_proxy",  default_rmk = "Pinned Proxy",  node = "_default",   global_flag = "use_proxy_list"  },
}

local KNOWN_DOM_PREFIXES = {
	["full"] = true,
	["domain"] = true,
	["keyword"] = true,
	["regexp"] = true,
	["geosite"] = true,
}

function parse_mixed_pin_list_text(raw_text)
	local i18n = require "luci.i18n"
	local domains, dom_seen = {}, {}
	local ip_cidrs, ip_seen = {}, {}
	local normalized_lines = {}
	local invalid = {}

	local function process_one_token(raw_tok, line_no)
		local t = api.trim(tostring(raw_tok or ""))
		if t == "" or t:sub(1, 1) == "#" or t:sub(1, 1) == ";" or t:sub(1, 2) == "//" then
			return
		end
		-- 1) Preserve regexp:... verbatim after prefix
		if t:lower():find("^regexp:") then
			local pat = api.trim(t:sub(8))
			if pat == "" then
				invalid[#invalid + 1] = { line = line_no, token = raw_tok, reason = i18n.translate("Empty regexp pattern") }
				return
			end
			local entry = "regexp:" .. pat
			local k = entry:lower()
			if not dom_seen[k] then
				dom_seen[k] = true
				domains[#domains + 1] = entry
				normalized_lines[#normalized_lines + 1] = entry
			end
			return
		end

		-- 2) Strip URL scheme, userinfo, path/query/fragment if user pasted a full URL
		if t:find("://", 1, true) then
			t = t:gsub("^%a[%w%+%-%.]*://", ""):gsub("[/%?#].*$", ""):gsub("^[^@]+@", "")
			t = api.trim(t)
		end

		-- 3) Reject geoip:... in custom lists with a clear pointer to built-in rule-sets
		if t:lower():find("^geoip[/:]") then
			invalid[#invalid + 1] = {
				line = line_no,
				token = raw_tok,
				reason = i18n.translate("GeoIP sets belong in Built-in Rule-Sets (.srs) below"),
			}
			return
		end

		-- 4) Handle bracketed IPv6 ([2001:db8::1] or [2001:db8::1]:443 or [2001:db8::]/32)
		if t:sub(1, 1) == "[" then
			local inner, rest = t:match("^%[([^%]]+)%](.*)$")
			if inner then
				rest = api.trim(rest or "")
				if rest == "" or rest:match("^:%d+$") then
					t = inner
				elseif rest:match("^/%d+$") then
					t = inner .. rest
				end
			end
		end

		-- 5) Normalize geosite/foo -> geosite:foo
		if t:lower():find("^geosite/") then
			t = "geosite:" .. t:sub(9)
		end

		-- 6) Strip accidental :port on non-prefixed IPv4/hostnames (e.g. 1.2.3.4:8080 or example.com:443)
		local pfx_cand, after_colon = t:match("^([%w_%-%.]+):(.+)$")
		if pfx_cand and after_colon and not t:find(":", #pfx_cand + 2, true) then
			if not KNOWN_DOM_PREFIXES[pfx_cand:lower()] and after_colon:match("^%d+$") then
				t = pfx_cand
			elseif pfx_cand:lower() == "full" or pfx_cand:lower() == "domain" then
				after_colon = after_colon:gsub("[/%?#].*$", ""):gsub(":%d+$", "")
				t = pfx_cand:lower() .. ":" .. after_colon
			end
		end

		-- 7) Check IPv4 / IPv6 / CIDR first
		local cidr, ip_key = canon_ip_rule_token(t)
		if cidr and ip_key then
			if not ip_seen[ip_key] then
				ip_seen[ip_key] = true
				ip_cidrs[#ip_cidrs + 1] = cidr
				normalized_lines[#normalized_lines + 1] = cidr
			end
			return
		end
		-- Catch malformed IP/CIDR (e.g. 1.2.3.4/99 or 999.1.1.1) before domain parser
		if t:match("^%d+%.%d+%.%d+%.%d+") or (t:find(":", 1, true) and not pfx_cand) or t:find("/", 1, true) then
			invalid[#invalid + 1] = {
				line = line_no,
				token = raw_tok,
				reason = i18n.translate("Invalid IP address or CIDR mask"),
			}
			return
		end

		-- 8) Domain / rule token validation
		local pfx, body = t:match("^([%a]+):(.+)$")
		if pfx then
			pfx = pfx:lower()
			body = api.trim(body)
			if not KNOWN_DOM_PREFIXES[pfx] then
				invalid[#invalid + 1] = {
					line = line_no,
					token = raw_tok,
					reason = i18n.translate("Unsupported prefix (use full:, domain:, keyword:, regexp:, or geosite:)"),
				}
				return
			end
			if pfx == "keyword" then
				local kw = body:lower()
				if kw == "" or kw:find("%s") then
					invalid[#invalid + 1] = { line = line_no, token = raw_tok, reason = i18n.translate("Invalid keyword token") }
					return
				end
				local entry = "keyword:" .. kw
				if not dom_seen[entry] then
					dom_seen[entry] = true
					domains[#domains + 1] = entry
					normalized_lines[#normalized_lines + 1] = entry
				end
				return
			elseif pfx == "geosite" then
				local gs = body:lower()
				if not gs:match("^[%w_%-!@%.]+$") then
					invalid[#invalid + 1] = { line = line_no, token = raw_tok, reason = i18n.translate("Invalid geosite tag name") }
					return
				end
				local entry = "geosite:" .. gs
				if not dom_seen[entry] then
					dom_seen[entry] = true
					domains[#domains + 1] = entry
					normalized_lines[#normalized_lines + 1] = entry
				end
				return
			else
				-- full: or domain:
				local host = body:lower():gsub("[/%?#].*$", ""):gsub(":%d+$", ""):gsub("^%*%.", ""):gsub("^%.+", ""):gsub("%.+$", "")
				if host == "" or not datatypes.hostname(host) or (pfx == "domain" and not host:find(".", 1, true)) then
					invalid[#invalid + 1] = { line = line_no, token = raw_tok, reason = i18n.translate("Invalid domain name") }
					return
				end
				local entry = (pfx == "full") and ("full:" .. host) or host
				if not dom_seen[entry] then
					dom_seen[entry] = true
					domains[#domains + 1] = entry
					normalized_lines[#normalized_lines + 1] = entry
				end
				return
			end
		end

		-- Bare domain / wildcard domain (*.example.com or .example.com or example.com)
		local bare = t:lower():gsub("^%*%.", ""):gsub("^%.+", ""):gsub("%.+$", ""):gsub("[/%?#].*$", "")
		if bare == "localhost" then
			local entry = "full:localhost"
			if not dom_seen[entry] then
				dom_seen[entry] = true
				domains[#domains + 1] = entry
				normalized_lines[#normalized_lines + 1] = entry
			end
			return
		end
		if bare == "" or not datatypes.hostname(bare) then
			invalid[#invalid + 1] = { line = line_no, token = raw_tok, reason = i18n.translate("Invalid domain or IP format") }
			return
		end
		if not bare:find(".", 1, true) then
			invalid[#invalid + 1] = {
				line = line_no,
				token = raw_tok,
				reason = i18n.translate("Missing domain TLD (use keyword: for keyword match or full: for single LAN hostname)"),
			}
			return
		end
		if not dom_seen[bare] then
			dom_seen[bare] = true
			domains[#domains + 1] = bare
			normalized_lines[#normalized_lines + 1] = bare
		end
	end

	local line_no = 0
	for raw_line in tostring(raw_text or ""):gsub("\r\n", "\n"):gmatch("[^\n]+") do
		line_no = line_no + 1
		local clean_line = raw_line:gsub("%s+#.*$", ""):gsub("^%s*#.*$", ""):gsub("%s+//.*$", ""):gsub("^%s*//.*$", "")
		clean_line = api.trim(clean_line)
		if clean_line ~= "" and clean_line:sub(1, 1) ~= ";" then
			if clean_line:lower():find("^regexp:") then
				process_one_token(clean_line, line_no)
			else
				for tok in clean_line:gmatch("[^,%s;]+") do
					process_one_token(tok, line_no)
				end
			end
		end
	end

	return {
		domains = domains,
		ip_cidrs = ip_cidrs,
		normalized_text = table.concat(normalized_lines, "\n"),
		invalid = invalid,
	}
end

function inspect_pin_lists_editor(custom_uci)
	local uci = custom_uci or api.uci
	local cfg = api.c_config
	local lists = {}
	local pin_ids = { spl_pin_block = "block", spl_pin_direct = "direct", spl_pin_proxy = "proxy" }
	local pin_claimed_dom = {}
	local pin_claimed_ip = {}

	for _, sp in ipairs(PIN_LIST_SPECS) do
		local sec = uci:get_all(cfg, sp.rid)
		local doms, ips, lines = {}, {}, {}
		local enabled = true
		if sec and sec[".type"] == "simple_shunt_rule" then
			enabled = (tostring(sec.enabled or "1") ~= "0")
			for _, d in ipairs(to_array(sec.domains)) do
				local dt = api.trim(tostring(d or ""))
				if dt ~= "" then
					doms[#doms + 1] = dt
					lines[#lines + 1] = dt
					if enabled then pin_claimed_dom[canon_domain_rule_token(dt)] = true end
				end
			end
			for _, ip in ipairs(to_array(sec.ip_cidrs)) do
				local it = api.trim(tostring(ip or ""))
				if it ~= "" then
					ips[#ips + 1] = it
					lines[#lines + 1] = it
					local _, ik = canon_ip_rule_token(it)
					if enabled and ik then pin_claimed_ip[ik] = true end
				end
			end
		end
		lists[sp.key] = {
			rid = sp.rid,
			exists = (sec ~= nil),
			enabled = enabled,
			domains = doms,
			ip_cidrs = ips,
			dom_count = #doms,
			ip_count = #ips,
			total = #doms + #ips,
			text = table.concat(lines, "\n"),
			inherited = {},
			inherited_count = 0,
		}
	end

	-- Collect custom domains/IPs from OTHER unconstrained global shunt rules so Single-Node users see 100% of active custom entries
	uci:foreach(cfg, "simple_shunt_rule", function(r)
		local rid = r[".name"] or ""
		if pin_ids[rid] or not is_global_unconstrained_shunt_rule(r) then return end
		local tgt = api.trim(tostring(r.node or "_default"))
		local bkey = (tgt == "_blackhole" and "block") or (tgt == "_direct" and "direct") or "proxy"
		local bucket = lists[bkey]
		local rmk = r.remarks or rid
		for _, raw in ipairs(to_array(r.domains)) do
			local tok = canon_domain_rule_token(raw)
			if tok ~= "" and not tok:find("^rule%-set:") and not tok:find("^rs:") and not pin_claimed_dom[tok] then
				pin_claimed_dom[tok] = true
				bucket.inherited[#bucket.inherited + 1] = { value = tok, rule = rmk, rid = rid }
			end
		end
		for _, raw in ipairs(to_array(r.ip_cidrs)) do
			local cidr, ik = canon_ip_rule_token(raw)
			if cidr and ik and not pin_claimed_ip[ik] then
				pin_claimed_ip[ik] = true
				bucket.inherited[#bucket.inherited + 1] = { value = cidr, rule = rmk, rid = rid }
			end
		end
		bucket.inherited_count = #bucket.inherited
	end)

	return {
		block = lists.block,
		direct = lists.direct,
		proxy = lists.proxy,
		total_pin = lists.block.total + lists.direct.total + lists.proxy.total,
		total_with_inherited = lists.block.total + lists.direct.total + lists.proxy.total
			+ lists.block.inherited_count + lists.direct.inherited_count + lists.proxy.inherited_count,
	}
end

function apply_pin_lists_to_uci(custom_uci, payload)
	local i18n = require "luci.i18n"
	local uci = custom_uci or api.uci
	local cfg = api.c_config
	payload = type(payload) == "table" and payload or {}

	local parsed_by_key = {}
	local all_invalid = {}
	for _, sp in ipairs(PIN_LIST_SPECS) do
		local raw_txt = payload[sp.key .. "_text"]
		if raw_txt == nil and type(payload[sp.key]) == "table" then
			raw_txt = payload[sp.key].text
		end
		local p = parse_mixed_pin_list_text(raw_txt or "")
		parsed_by_key[sp.key] = p
		for _, inv in ipairs(p.invalid) do
			all_invalid[#all_invalid + 1] = {
				box = sp.key,
				line = inv.line,
				token = inv.token,
				reason = inv.reason,
			}
		end
	end

	if #all_invalid > 0 and not payload.allow_skip_invalid then
		local first = all_invalid[1]
		local box_lbl = (first.box == "block" and i18n.translate("Block List"))
			or (first.box == "direct" and i18n.translate("Direct List"))
			or i18n.translate("Proxy List")
		return false, {
			invalid = all_invalid,
			message = string.format("%s [%s]: %s", box_lbl, tostring(first.token), tostring(first.reason)),
		}
	end

	-- Cross-list deduplication in strict precedence order: block > direct > proxy
	local global_dom_seen = {}
	local global_ip_seen = {}
	local cross_deduped = {}
	for _, sp in ipairs(PIN_LIST_SPECS) do
		local p = parsed_by_key[sp.key]
		local en_val = payload[sp.key .. "_enabled"]
		local is_en = (en_val == nil) or (tostring(en_val) ~= "0" and en_val ~= false)
		local kept_doms = {}
		for _, d in ipairs(p.domains) do
			local dk = d:lower()
			if global_dom_seen[dk] then
				cross_deduped[#cross_deduped + 1] = { token = d, winner = global_dom_seen[dk], dropped_from = sp.key }
			else
				if is_en then global_dom_seen[dk] = sp.key end
				kept_doms[#kept_doms + 1] = d
			end
		end
		local kept_ips = {}
		for _, cidr in ipairs(p.ip_cidrs) do
			local _, ik = canon_ip_rule_token(cidr)
			ik = ik or cidr:lower()
			if global_ip_seen[ik] then
				cross_deduped[#cross_deduped + 1] = { token = cidr, winner = global_ip_seen[ik], dropped_from = sp.key }
			else
				if is_en then global_ip_seen[ik] = sp.key end
				kept_ips[#kept_ips + 1] = cidr
			end
		end
		p.domains = kept_doms
		p.ip_cidrs = kept_ips
		p.is_en = is_en
	end

	local created_rids = {}
	local deleted_rids = {}
	local active_pin_rids = {}
	for _, sp in ipairs(PIN_LIST_SPECS) do
		local p = parsed_by_key[sp.key]
		local has_entries = (#p.domains > 0 or #p.ip_cidrs > 0)
		local existing = uci:get_all(cfg, sp.rid)
		if has_entries then
			if not existing then
				uci:section(cfg, "simple_shunt_rule", sp.rid)
				uci:set(cfg, sp.rid, "remarks", i18n.translate(sp.default_rmk))
				uci:set(cfg, sp.rid, "node", sp.node)
				created_rids[#created_rids + 1] = sp.rid
			else
				if not existing.remarks or existing.remarks == "" then
					uci:set(cfg, sp.rid, "remarks", i18n.translate(sp.default_rmk))
				end
				if sp.key == "block" or sp.key == "direct" then
					uci:set(cfg, sp.rid, "node", sp.node)
				elseif not existing.node or existing.node == "" or existing.node == "_direct" or existing.node == "_blackhole" then
					uci:set(cfg, sp.rid, "node", "_default")
				end
			end
			uci:set(cfg, sp.rid, "enabled", p.is_en and "1" or "0")
			if #p.domains > 0 then
				uci:set_list(cfg, sp.rid, "domains", p.domains)
			else
				uci:delete(cfg, sp.rid, "domains")
			end
			if #p.ip_cidrs > 0 then
				uci:set_list(cfg, sp.rid, "ip_cidrs", p.ip_cidrs)
			else
				uci:delete(cfg, sp.rid, "ip_cidrs")
			end
			uci:set(cfg, "@global[0]", sp.global_flag, "1")
			active_pin_rids[#active_pin_rids + 1] = sp.rid
		elseif existing then
			local has_rs = (#to_array(existing.rule_sets) > 0) or (#to_array(existing.rule_set_urls) > 0)
			if has_rs then
				uci:delete(cfg, sp.rid, "domains")
				uci:delete(cfg, sp.rid, "ip_cidrs")
			else
				uci:delete(cfg, sp.rid)
				deleted_rids[#deleted_rids + 1] = sp.rid
			end
		end
	end

	-- Ensure active spl_pin_* rules sit cleanly at the top of global shunt rules (right after any spl_dev_*/spl_dd_* device rules)
	if #created_rids > 0 and #active_pin_rids > 0 then
		local base_idx = nil
		local dev_ids, other_ids = {}, {}
		local pin_set = { spl_pin_block = true, spl_pin_direct = true, spl_pin_proxy = true }
		uci:foreach(cfg, "simple_shunt_rule", function(r)
			local ri = tonumber(r[".index"])
			if ri and (not base_idx or ri < base_idx) then base_idx = ri end
			local rid = r[".name"] or ""
			if rid ~= "" and not pin_set[rid] then
				if rid:find("^spl_dev_") or rid:find("^spl_dd_") then
					dev_ids[#dev_ids + 1] = rid
				else
					other_ids[#other_ids + 1] = rid
				end
			end
		end)
		local present_pins = {}
		for _, sp in ipairs(PIN_LIST_SPECS) do
			if uci:get_all(cfg, sp.rid) then present_pins[#present_pins + 1] = sp.rid end
		end
		local desired_order = {}
		for _, id in ipairs(dev_ids) do desired_order[#desired_order + 1] = id end
		for _, id in ipairs(present_pins) do desired_order[#desired_order + 1] = id end
		for _, id in ipairs(other_ids) do desired_order[#desired_order + 1] = id end
		base_idx = base_idx or 0
		for idx, oid in ipairs(desired_order) do
			pcall(function() uci:reorder(cfg, oid, base_idx + idx - 1) end)
		end
	end

	return true, {
		created_rids = created_rids,
		deleted_rids = deleted_rids,
		cross_deduped = cross_deduped,
	}
end

-- Ensure Global Singleton 'simpleshunt' exists and matches an installed core
function ensure_singleton_shunt()
	local uci = api.uci
	local cfg = api.c_config
	local changed = false
	local fallback_core = "sing-box"

	local _seq = 0
	local function alloc_rule_uid(hint)
		if hint and hint ~= "" and not uci:get_all(cfg, hint) then
			return hint
		end
		for _ = 1, 12 do
			local r = api.gen_random_char(6)
			if r and r ~= "" and not uci:get_all(cfg, "spl_" .. r) then
				return "spl_" .. r
			end
		end
		while true do
			_seq = _seq + 1
			local cand = string.format("spl_%d_%d", os.time() % 100000, _seq)
			if not uci:get_all(cfg, cand) then
				return cand
			end
		end
	end

	local spl = uci:get_all(cfg, SINGLETON_ID)
	local created_fresh = false
	if not spl then
		created_fresh = true
		uci:section(cfg, "nodes", SINGLETON_ID)
		uci:set(cfg, SINGLETON_ID, "remarks", "简洁分流")
		uci:set(cfg, SINGLETON_ID, "type", fallback_core)
		uci:set(cfg, SINGLETON_ID, "protocol", "_shunt")
		uci:set(cfg, SINGLETON_ID, "shunt_mode", "simple")
		changed = true
	else
		if spl.protocol ~= "_shunt" then uci:set(cfg, SINGLETON_ID, "protocol", "_shunt"); changed = true end
		if spl.shunt_mode ~= "simple" then uci:set(cfg, SINGLETON_ID, "shunt_mode", "simple"); changed = true end
		if not spl.remarks or api.trim(spl.remarks) == "" then uci:set(cfg, SINGLETON_ID, "remarks", "简洁分流"); changed = true end
	end

	local cur_type = uci:get(cfg, SINGLETON_ID, "type") or fallback_core
	if cur_type ~= "sing-box" then
		uci:set(cfg, SINGLETON_ID, "type", "sing-box")
		changed = true
	end

	if created_fresh then
		local rule_cnt = 0
		uci:foreach(cfg, "simple_shunt_rule", function()
			rule_cnt = rule_cnt + 1
		end)
		if rule_cnt == 0 then
			for _, p in ipairs(get_active_scenario_presets()) do
				local uid = alloc_rule_uid(p.id)
				write_preset_rule(uci, cfg, uid, p)
			end
			changed = true
		end
	end

	if changed then
		api.uci_save(uci, cfg, true, false)
	end
	if migrate_custom_lists_to_simple_shunt(uci) then
		changed = true
	end
	return SINGLETON_ID, changed
end

-- Derive ordered, human-readable DNS query path steps directly from live UCI configuration
local RCODE_ALIASES = {
	success = "NOERROR",
	noerror = "NOERROR",
	format_error = "FORMERR",
	formerr = "FORMERR",
	server_failure = "SERVFAIL",
	servfail = "SERVFAIL",
	name_error = "NXDOMAIN",
	nxdomain = "NXDOMAIN",
	not_implemented = "NOTIMP",
	notimp = "NOTIMP",
	refused = "REFUSED",
}

function parse_dns_overrides(raw_val)
	local res = {
		entries = {},
		hosts_exact = {},
		skipped = {},
		active_count = 0,
	}
	local lines = {}
	if type(raw_val) == "table" then
		for _, item in ipairs(raw_val) do
			for ln in tostring(item or ""):gmatch("[^\r\n]+") do
				lines[#lines + 1] = ln
			end
		end
	elseif type(raw_val) == "string" and raw_val ~= "" then
		for ln in raw_val:gmatch("[^\r\n]+") do
			lines[#lines + 1] = ln
		end
	else
		return res
	end

	for _, raw_line in ipairs(lines) do
		local line = api.trim(raw_line)
		if line ~= "" and line:sub(1, 1) ~= "#" and line:sub(1, 2) ~= "//" and line:sub(1, 1) ~= ";" then
			line = api.trim(line:gsub("%s+#.*$", ""))
			-- Support: "<domains> <target> [proxy|direct]" or "<domains>=<target> [proxy|direct]"
			local dom_part, rest = line:match("^([^=%s]+)%s*[=%s]%s*(.+)$")
			if not dom_part or not rest then
				res.skipped[#res.skipped + 1] = line
			else
				local target, via = rest:match("^(.-)%s+([Pp][Rr][Oo][Xx][Yy])$")
				if not target then
					target, via = rest:match("^(.-)%s+([Dd][Ii][Rr][Ee][Cc][Tt])$")
				end
				if target and via then
					target = api.trim(target)
					via = via:lower()
				else
					target = api.trim(rest)
					via = nil
				end

				local exact_doms, suffix_doms = {}, {}
				for d_tok in dom_part:gmatch("[^,|]+") do
					local d = api.trim(d_tok):lower()
					if d ~= "" then
						if d:find("^full:") then
							local cd = d:sub(6)
							if cd ~= "" then exact_doms[#exact_doms + 1] = cd end
						elseif d:find("^domain:") then
							local cd = d:sub(8):gsub("^%+?%.", "")
							if cd ~= "" then suffix_doms[#suffix_doms + 1] = cd end
						elseif d:sub(1, 2) == "+." or d:sub(1, 2) == "*." then
							local cd = d:sub(3)
							if cd ~= "" then suffix_doms[#suffix_doms + 1] = cd end
						elseif d:sub(1, 1) == "." then
							local cd = d:sub(2)
							if cd ~= "" then suffix_doms[#suffix_doms + 1] = cd end
						elseif d:sub(1, 1) == "=" then
							local cd = d:sub(2)
							if cd ~= "" then exact_doms[#exact_doms + 1] = cd end
						else
							-- Default like Clash/NextBox: domain suffix match (covers domain + subdomains),
							-- EXCEPT when target is static IP(s) and domain has >= 2 labels without leading dot,
							-- where hosts_exact + suffix compatibility is handled per-kind below!
							suffix_doms[#suffix_doms + 1] = d
						end
					end
				end

				if #exact_doms == 0 and #suffix_doms == 0 then
					res.skipped[#res.skipped + 1] = line
				else
					local has_server_prefix = false
					if target:lower():find("^server:") then
						has_server_prefix = true
						target = api.trim(target:sub(8))
					end
					local tl = target:lower()
					if has_server_prefix and (tl == "system" or tl == "syslib" or tl == "local") then
						res.active_count = res.active_count + 1
						res.entries[#res.entries + 1] = {
							kind = "cname",
							system_only = true,
							exact = exact_doms,
							suffix = suffix_doms,
							raw_target = "server:system",
						}
					elseif tl:find("^rcode://") then
						local rc_name = tl:sub(9):gsub("/+$", "")
						local rcode = RCODE_ALIASES[rc_name]
						if not rcode then
							res.skipped[#res.skipped + 1] = line
						else
							res.active_count = res.active_count + 1
							res.entries[#res.entries + 1] = {
								kind = "rcode",
								rcode = rcode,
								exact = exact_doms,
								suffix = suffix_doms,
								raw_target = target,
							}
						end
					else
						-- Check if target is comma-separated IPv4/IPv6 static addresses
						local ips = {}
						local all_ips = true
						for ip_tok in target:gmatch("[^,]+") do
							local cip = api.trim(ip_tok)
							if cip ~= "" and (api.datatypes.ip4addr(cip) or api.datatypes.ip6addr(cip)) then
								ips[#ips + 1] = cip
							else
								all_ips = false
								break
							end
						end
						-- Note: if user explicitly wrote "via" (proxy/direct) or scheme:// or port :53, it's a DNS server, not static hosts!
						if not has_server_prefix and all_ips and #ips > 0 and not via and not dom_part:find("^%+?%.") and not dom_part:find("^%*%.") and not dom_part:find("^domain:") then
							-- Static IP mapping (e.g. nas.home.arpa 192.168.1.10): treat bare names as exact hostnames!
							local host_names = {}
							for _, d in ipairs(exact_doms) do host_names[#host_names + 1] = d end
							for _, d in ipairs(suffix_doms) do host_names[#host_names + 1] = d end
							for _, hn in ipairs(host_names) do
								res.hosts_exact[hn] = (#ips == 1) and ips[1] or ips
							end
							res.active_count = res.active_count + 1
							res.entries[#res.entries + 1] = {
								kind = "hosts",
								ips = ips,
								exact = host_names,
								suffix = {},
								raw_target = target,
							}
						elseif all_ips and #ips == 1 and (via or has_server_prefix) then
							-- Single IP with explicit "direct" or "proxy" -> UDP DNS server!
							res.active_count = res.active_count + 1
							res.entries[#res.entries + 1] = {
								kind = "server",
								proto = "udp",
								host = ips[1],
								port = 53,
								via = via,
								exact = exact_doms,
								suffix = suffix_doms,
								raw_target = target,
							}
						elseif not has_server_prefix and all_ips and #ips > 0 and not via then
							-- Wildcard suffix -> static IP (e.g. .home.arpa 192.168.1.10)
							res.active_count = res.active_count + 1
							res.entries[#res.entries + 1] = {
								kind = "hosts_suffix",
								ips = ips,
								exact = exact_doms,
								suffix = suffix_doms,
								raw_target = target,
							}
						elseif tl:find("^sdns://") and api.singbox_has_sdns() then
							local stamp_body = target:sub(8)
							if stamp_body ~= "" and not stamp_body:find("[%s;'\"`]") then
								res.active_count = res.active_count + 1
								res.entries[#res.entries + 1] = {
									kind = "server",
									proto = "sdns",
									stamp = target,
									via = via or "direct",
									exact = exact_doms,
									suffix = suffix_doms,
									raw_target = target,
								}
							else
								res.skipped[#res.skipped + 1] = line
							end
						else
							-- Parse DNS server URL: udp://, tcp://, tls://, quic://, https://, h3://, or IP:port
							local proto, host, port, path = nil, nil, nil, nil
							if tl:find("^https://") or tl:find("^h3://") or tl:find("^doh3://") then
								proto = tl:find("^https://") and "https" or "h3"
								local rest_u = target:gsub("^[%w]+://", "")
								local hp, pth = rest_u:match("^([^/]+)(/.*)$")
								hp = hp or rest_u
								path = (pth and pth ~= "") and pth or "/dns-query"
								local h_only, p_only = hp:match("^%[([^%]]+)%]:(%d+)$")
								if not h_only then h_only, p_only = hp:match("^([^:]+):(%d+)$") end
								host = h_only or hp:gsub("^%[", ""):gsub("%]$", "")
								port = tonumber(p_only) or 443
							elseif tl:find("^tls://") or tl:find("^quic://") or tl:find("^doq://") or tl:find("^udp://") or tl:find("^tcp://") then
								local sc = tl:match("^([%w]+)://")
								proto = (sc == "doq") and "quic" or sc
								local hp = target:gsub("^[%w]+://", ""):gsub("/.*$", "")
								local h_only, p_only = hp:match("^%[([^%]]+)%]:(%d+)$")
								if not h_only then h_only, p_only = hp:match("^([^:#]+)[:#](%d+)$") end
								host = h_only or hp:gsub("^%[", ""):gsub("%]$", "")
								port = tonumber(p_only) or ((proto == "tls" or proto == "quic") and 853 or 53)
							else
								local h_only, p_only = target:match("^%[([^%]]+)%]:(%d+)$")
								if not h_only then h_only, p_only = target:match("^([^:#]+)[:#](%d+)$") end
								if h_only and (api.datatypes.ip4addr(h_only) or api.datatypes.ip6addr(h_only) or api.datatypes.hostname(h_only)) then
									proto = "udp"
									host = h_only
									port = tonumber(p_only) or 53
								end
							end

							if proto and host and host ~= "" then
								res.active_count = res.active_count + 1
								res.entries[#res.entries + 1] = {
									kind = "server",
									proto = proto,
									host = host,
									port = port,
									path = path,
									via = via or "direct",
									exact = exact_doms,
									suffix = suffix_doms,
									raw_target = target,
								}
							elseif not has_server_prefix and not via and api.datatypes.hostname(target) then
								-- r53 Top 4: Surfboard [Host] CNAME alias (foo.com = bar.com).
								-- NEVER inject non-IP strings into Sing-Box hosts.predefined (which crashes Sing-Box)!
								local cname_dst = target:lower():gsub("%.$", "")
								local host_names = {}
								for _, d in ipairs(exact_doms) do host_names[#host_names + 1] = d end
								for _, d in ipairs(suffix_doms) do host_names[#host_names + 1] = d end
								res.active_count = res.active_count + 1
								res.entries[#res.entries + 1] = {
									kind = "cname",
									cname_target = cname_dst,
									exact = host_names,
									suffix = {},
									raw_target = cname_dst,
								}
							else
								res.skipped[#res.skipped + 1] = line
							end
						end
					end
				end
			end
		end
	end
	-- Second pass: if a CNAME alias points to a hostname defined as static IP in the same table, safely expand its IP(s)
	for _, e in ipairs(res.entries) do
		if e.kind == "cname" and e.cname_target and res.hosts_exact[e.cname_target] then
			local resolved_ips = res.hosts_exact[e.cname_target]
			local ip_arr = type(resolved_ips) == "table" and resolved_ips or { resolved_ips }
			e.kind = "hosts"
			e.ips = ip_arr
			for _, hn in ipairs(e.exact or {}) do
				res.hosts_exact[hn] = resolved_ips
			end
		end
	end
	return res
end

function build_dns_query_path(map_or_uci)
	local i18n = api.i18n
	local function get_g(opt)
		if map_or_uci and type(map_or_uci.get) == "function" then
			return map_or_uci:get("@global[0]", opt)
		end
		return api.uci_get_c("@global[0]", opt)
	end
	local function get_sec(sid)
		if not sid or sid == "" then return nil end
		if map_or_uci and type(map_or_uci.get) == "function" then
			return map_or_uci:get(sid)
		end
		return api.uci_get_c(sid)
	end

	local is_rh = api.is_returnhome_mode()
	local g_node = get_g("node") or ""
	local nsec = get_sec(g_node)
	local is_shunt = (nsec and nsec.protocol == "_shunt") and true or false

	-- 1. Describe Direct DNS
	local d_mode = get_g("direct_dns_mode") or ""
	local direct_addr
	if d_mode == "doh" then
		direct_addr = api.trim((get_g("direct_dns_doh") or (is_rh and "https://1.1.1.1/dns-query" or "https://223.5.5.5/dns-query")):match("^([^,%s]+)") or "")
	elseif d_mode == "udp" or d_mode == "tcp" then
		direct_addr = d_mode:upper() .. "://" .. (get_g("direct_dns") or (is_rh and "1.1.1.1" or "223.5.5.5"))
	else
		direct_addr = i18n.translate("WAN / Local ISP DNS")
	end

	-- 2. Describe Remote DNS
	local dns_m = is_shunt and "sing-box" or (get_g("dns_mode") or "sing-box")
	local v2_m = get_g("v2ray_dns_mode") or "doh"
	local remote_addr
	if dns_m ~= "tcp" and dns_m ~= "udp" then
		if v2_m == "doh" or v2_m == "http3" then
			local raw_doh = api.trim((get_g("remote_dns_doh") or (is_rh and "https://223.5.5.5/dns-query" or "https://cloudflare-dns.com/dns-query,1.1.1.1")):match("^([^,%s]+)") or "")
			remote_addr = ((v2_m == "http3") and "H3 " or "") .. raw_doh
		elseif v2_m == "tls" or v2_m == "quic" then
			local raw_dot = api.trim((get_g("remote_dns_dot") or "1.1.1.1"):match("^([^,%s]+)") or "")
			remote_addr = ((v2_m == "quic") and "DoQ://" or "DoT://") .. raw_dot
		else
			remote_addr = (v2_m:upper()) .. "://" .. (get_g("remote_dns") or "1.1.1.1")
		end
	else
		remote_addr = (dns_m:upper()) .. "://" .. (get_g("remote_dns") or "1.1.1.1")
	end

	local steps = {}
	local coop_on = (get_g("dns_coop_enable") == "1")
	local coop_port = api.get_cache_var("DNS_COOP_ACTIVE_PORT") or get_g("dns_coop_port") or "1253"
	if coop_on then
		steps[#steps + 1] = {
			kind = "coop",
			badge = i18n.translate("Co-op Entry"),
			scope = "AdGuardHome / MosDNS",
			server = "127.0.0.1:" .. tostring(coop_port),
			note = i18n.translate("No port-53 hijack · Keeps real LAN client IP"),
		}
	end

	-- DNS Overrides (highest user-configured per-domain priority, ahead of FakeIP)
	local ov = parse_dns_overrides(get_g("dns_overrides"))
	if ov and ov.active_count > 0 then
		local ov_note = i18n.translate("Matches ahead of FakeIP & Shunt Rules (Unlock DNS / Split-DNS / Static IP)")
		if #ov.skipped > 0 then
			ov_note = ov_note .. string.format(" · " .. i18n.translate("%d invalid line(s) skipped"), #ov.skipped)
		end
		local sample_srvs = {}
		for i = 1, math.min(2, #ov.entries) do
			local e = ov.entries[i]
			sample_srvs[#sample_srvs + 1] = e.raw_target .. (e.via and (" [" .. e.via .. "]") or "")
		end
		if #ov.entries > 2 then sample_srvs[#sample_srvs + 1] = "..." end
		steps[#steps + 1] = {
			kind = "coop",
			badge = i18n.translate("DNS Override"),
			scope = string.format(i18n.translate("Custom Domain Overrides (%d active)"), ov.active_count),
			server = table.concat(sample_srvs, " / "),
			note = ov_note,
		}
	end

	-- Count subscriptions with private DNS
	local sub_dns_cnt = 0
	api.uci_foreach_c("subscribe_list", function(s)
		if s.sub_auto_dns ~= "0" and s.sub_dns and s.sub_dns ~= "" then
			sub_dns_cnt = sub_dns_cnt + 1
		end
	end)
	steps[#steps + 1] = {
		kind = "direct",
		badge = i18n.translate("Bootstrap"),
		scope = i18n.translate("Proxy Node Server Domains"),
		server = (sub_dns_cnt > 0)
			and (i18n.translate("Subscription Exclusive DNS") .. " (" .. sub_dns_cnt .. ") / " .. direct_addr)
			or direct_addr,
		note = i18n.translate("Direct anti-loop resolution"),
	}

	if is_shunt then
		local takeover = (nsec.simple_takeover or "1") ~= "0"
		local global_fake = api.is_fakedns_enabled(nsec)
		local crl = load_custom_rule_lists(is_rh)
		if (not takeover) or crl.has_block or crl.has_direct or crl.has_user_proxy or crl.has_promoted_proxy then
			steps[#steps + 1] = {
				kind = "list",
				badge = i18n.translate("Pre-Match Lists"),
				scope = "block_host / direct_host / proxy_host",
				server = "NOERROR / " .. direct_addr .. " / " .. remote_addr,
				note = takeover and i18n.translate("Highest-priority user domain overrides") or i18n.translate("Hybrid custom list priority"),
			}
		end

		local dom_rule_cnt = 0
		api.uci_foreach_c("simple_shunt_rule", function(r)
			if r.enabled ~= "0" and r.node and r.node ~= "" then
				if #(to_array(r.rule_sets)) > 0 or #(to_array(r.domains)) > 0 or #(to_array(r.rule_set_urls)) > 0 then
					dom_rule_cnt = dom_rule_cnt + 1
				end
			end
		end)
		steps[#steps + 1] = {
			kind = "proxy",
			badge = i18n.translate("Shunt Rules"),
			scope = string.format(i18n.translate("Simple Shunt Domain Channels (%d active)"), dom_rule_cnt),
			server = remote_addr .. (global_fake and " / FakeIP (198.18.0.0/16)" or ""),
			note = i18n.translate("Routed via each matched rule's outbound (Direct rules use Direct DNS)"),
		}

		local eff_def = get_effective_default_node(nsec)
		local def_is_direct = is_rh or (eff_def == "_direct")
		local final_fake = (not def_is_direct) and global_fake
		if not def_is_direct and is_cn_dns_fallback_enabled(nsec) then
			local has_eval = takeover and api.is_singbox_extended() and not final_fake
			steps[#steps + 1] = {
				kind = "direct",
				badge = i18n.translate("CN Fallback"),
				scope = has_eval and "geosite/cn + evaluate & match_response (geoip/cn)" or "geosite/geolocation-cn & geosite/cn",
				server = direct_addr,
				note = has_eval and i18n.translate("Sing-Box 1.14 native response match · Nearest domestic CDN") or i18n.translate("Nearest domestic CDN · Zero pollution leak"),
			}
		end

		steps[#steps + 1] = {
			kind = def_is_direct and "direct" or (final_fake and "fakeip" or "proxy"),
			badge = "Final",
			scope = i18n.translate("All Remaining Domains"),
			server = def_is_direct and direct_addr or (final_fake and ("FakeIP → " .. remote_addr) or remote_addr),
			note = def_is_direct and i18n.translate("Direct resolution") or i18n.translate("Encrypted via Default Outbound"),
		}
	else
		local use_block = (get_g("use_block_list") ~= "0")
		local use_direct = (get_g("use_direct_list") ~= "0")
		local use_proxy = (get_g("use_proxy_list") ~= "0")
		local gfw_on = (get_g("use_gfw_list") == "1")
		local chn_m = get_g("chn_list") or (is_rh and "proxy" or "direct")
		local tcp_m = get_g("tcp_proxy_mode") or "proxy"
		local fake_on = (get_g("remote_fakedns") == "1")

		if use_block or use_direct or use_proxy then
			steps[#steps + 1] = {
				kind = "list",
				badge = i18n.translate("Custom Lists"),
				scope = "block_host / direct_host / proxy_host",
				server = direct_addr .. " / " .. remote_addr,
				note = i18n.translate("Highest-priority user domain overrides"),
			}
		end
		if gfw_on then
			steps[#steps + 1] = {
				kind = fake_on and "fakeip" or "proxy",
				badge = "GFWList",
				scope = "gfwlist",
				server = fake_on and ("FakeIP → " .. remote_addr) or remote_addr,
				note = i18n.translate("Via global proxy outbound"),
			}
		end
		if chn_m ~= "0" then
			local chn_proxy = (chn_m == "proxy")
			steps[#steps + 1] = {
				kind = chn_proxy and "proxy" or "direct",
				badge = "CHNList",
				scope = "chnlist (.cn)",
				server = chn_proxy and remote_addr or direct_addr,
				note = chn_proxy and i18n.translate("Return-to-China proxy DNS") or i18n.translate("Domestic direct CDN resolution"),
			}
		end
		local raw_dtag = get_g("chinadns_ng_default_tag") or "none"
		if raw_dtag == "smart" or raw_dtag == "" then raw_dtag = "none" end
		local eff_dtag = raw_dtag
		if (gfw_on and chn_m == "0") or chn_m == "proxy" or tcp_m == "disable" then
			eff_dtag = "chn"
		elseif chn_m == "0" and not gfw_on and tcp_m ~= "disable" then
			eff_dtag = "gfw"
		end
		if eff_dtag == "chn" then
			steps[#steps + 1] = {
				kind = "direct",
				badge = "Final",
				scope = i18n.translate("All Remaining Domains"),
				server = direct_addr,
				note = i18n.translate("Direct resolution"),
			}
		elseif eff_dtag == "gfw" then
			steps[#steps + 1] = {
				kind = fake_on and "fakeip" or "proxy",
				badge = "Final",
				scope = i18n.translate("All Remaining Domains"),
				server = fake_on and ("FakeIP → " .. remote_addr) or remote_addr,
				note = i18n.translate("Via global proxy outbound"),
			}
		else
			local rem_disp = fake_on and ("FakeIP(" .. remote_addr .. ")") or remote_addr
			steps[#steps + 1] = {
				kind = "direct",
				badge = "Final",
				scope = i18n.translate("All Remaining Domains"),
				server = direct_addr .. " ⇄ " .. rem_disp,
				note = i18n.translate("ChinaDNS-NG Smart Match (CN IP → Direct, Non-CN → Remote)"),
			}
		end
	end

	return steps
end
