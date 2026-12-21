-- Copyright (C) 2026 Openwrt-Passwall Organization
-- Simple Shunt (简洁分流) core helper for Sing-Box, Xray, and DNS/Firewall helpers

module("luci.passwall.util_simple_shunt", package.seeall)
local api = require "luci.passwall.api"
local datatypes = api.datatypes

OFFICIAL_RULESET_BASE = "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo"
MIRROR_RULESET_BASE = "https://cdn.jsdelivr.net/gh/MetaCubeX/meta-rules-dat@sing/geo"
DEFAULT_RULESET_BASE = "auto"
DEFAULT_FALLBACK_GH_PROXY = "https://gh-proxy.org/"
DEFAULT_HEALTH_URL = "https://www.gstatic.com/generate_204"
DEFAULT_HEALTH_INTERVAL = "3m"
DEFAULT_FAILBACK_TOLERANCE = 30000
DEFAULT_UPDATE_INTERVAL = "1d"

RULESET_URL_BASES = {
	{ key = "auto", label = "Auto (GitHub Raw when proxied, jsDelivr CDN when direct)" },
	{ key = "https://cdn.jsdelivr.net/gh/MetaCubeX/meta-rules-dat@sing/geo", label = "jsDelivr CDN" },
	{ key = "https://fastly.jsdelivr.net/gh/MetaCubeX/meta-rules-dat@sing/geo", label = "jsDelivr CDN (Fastly)" },
	{ key = "https://testingcf.jsdelivr.net/gh/MetaCubeX/meta-rules-dat@sing/geo", label = "jsDelivr CDN (Cloudflare)" },
	{ key = "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo", label = "GitHub Raw" },
}

-- Curated rule sets from MetaCubeX/meta-rules-dat@sing/geo (compatible with Sing-Box .srs and Xray geodat)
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
	local inner_fakedns = (shunt_node.fakedns == "1")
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
			if not (inner_fakedns and r.fakedns == "1") then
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

function normalize_group(g)
	return ""
end

function get_active_scenario_presets(force_mode)
	local is_rh = (force_mode == "returnhome") or (force_mode ~= "outbound" and api.is_returnhome_mode())
	return is_rh and RETURNHOME_PRESETS or DEFAULT_PRESETS
end

-- Check whether existing rules are purely untouched built-in presets of a given list
local function rules_match_only_builtin(preset_list)
	local allowed_ids, allowed_rmks = {}, {}
	for _, p in ipairs(preset_list) do
		allowed_ids[p.id] = p
		allowed_rmks[p.remarks] = p
	end
	local count = 0
	local all_builtin = true
	api.uci:foreach(api.c_config, "simple_shunt_rule", function(r)
		count = count + 1
		local p = allowed_ids[r[".name"]] or allowed_rmks[r.remarks or ""]
		if not p then
			all_builtin = false
			return false
		end
		local node_ok = (not r.node) or (r.node == (p.node or "_default")) or (p.id == "spl_ai" and (r.node == "_default" or r.node == "_ai_sticky"))
		if (not node_ok)
			or r.proxy_tag or r.fallback_nodes or r.rule_set_urls or r.ip_cidrs or r.sources or r.port or r.invert == "1" then
			all_builtin = false
			return false
		end
	end)
	return all_builtin, count
end

function write_preset_rule(uci, cfg, uid, p)
	uci:section(cfg, "simple_shunt_rule", uid)
	uci:set(cfg, uid, "enabled", p.enabled or "1")
	uci:set(cfg, uid, "remarks", p.remarks)
	if p.rule_sets and #p.rule_sets > 0 then
		uci:set_list(cfg, uid, "rule_sets", p.rule_sets)
	end
	if p.domains and #p.domains > 0 then
		uci:set_list(cfg, uid, "domains", p.domains)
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
	uci:foreach(cfg, "simple_shunt_rule", function(r)
		rm_ids[#rm_ids + 1] = r[".name"]
	end)
	for _, rid in ipairs(rm_ids) do
		uci:delete(cfg, rid)
	end
	for _, p in ipairs(dst_presets) do
		write_preset_rule(uci, cfg, p.id, p)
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
		if not existing_ids[p.id] and not existing_remarks[p.remarks] then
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
		if e.node_type == "normal" or e.protocol == "_urltest" or e.protocol == "_balancing" or e.protocol == "_iface" then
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
		if e.protocol and (e.protocol == "_urltest" or e.protocol == "_balancing") then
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
function parse_ruleset_spec(base, raw_val, gh_proxy, use_direct_dl)
	local v = api.trim(raw_val or "")
	if v == "" or v:sub(1, 1) == "#" then return nil end

	-- Strip optional PassWall prefixes rule-set: / rs:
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
		local final_url = use_direct_dl and rewrite_direct_ruleset_url(v, gh_proxy) or v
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
		url = rewrite_direct_ruleset_url(url, gh_proxy)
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
					dom_lines[#dom_lines + 1] = d:sub(9)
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
	local exact, suffix, keyword, regex, xray_list, rulesets = {}, {}, {}, {}, {}, {}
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
				if d ~= "" then
					exact[#exact + 1] = d
					xray_list[#xray_list + 1] = "full:" .. d
				end
			elseif line:find("domain:", 1, true) == 1 then
				local d = api.trim(line:sub(8)):gsub("^%.+", "")
				if d ~= "" then
					suffix[#suffix + 1] = d
					xray_list[#xray_list + 1] = "domain:" .. d
				end
			elseif line:find("keyword:", 1, true) == 1 then
				local d = api.trim(line:sub(9))
				if d ~= "" then
					keyword[#keyword + 1] = d
					xray_list[#xray_list + 1] = d
				end
			elseif line:find("regexp:", 1, true) == 1 then
				local d = api.trim(line:sub(8))
				if d ~= "" then
					regex[#regex + 1] = d
					xray_list[#xray_list + 1] = "regexp:" .. d
				end
			else
				local d = api.get_std_domain(line)
				if d ~= "" then
					suffix[#suffix + 1] = d
					xray_list[#xray_list + 1] = "domain:" .. d
				end
			end
		end
	end
	return {
		exact = exact,
		suffix = suffix,
		keyword = keyword,
		regex = regex,
		xray = xray_list,
		rulesets = rulesets,
	}
end

-- Parse IP/CIDR entries (including inline geoip: and rule-set: lines)
local function collect_ips(raw_ips)
	local cidrs, xray_ips, rulesets = {}, {}, {}
	local is_private = false
	for _, line in ipairs(to_array(raw_ips)) do
		if line ~= "" and line:sub(1, 1) ~= "#" then
			if line == "geoip:private" or line == "geoip/private" then
				is_private = true
				xray_ips[#xray_ips + 1] = "geoip:private"
			elseif line:find("^geoip[/:]") then
				local code = api.trim(line:sub(7))
				if code ~= "" then
					rulesets[#rulesets + 1] = "geoip/" .. code
				end
			elseif line:find("rule-set:", 1, true) == 1 or line:find("rs:", 1, true) == 1 then
				rulesets[#rulesets + 1] = line
			else
				cidrs[#cidrs + 1] = line
				xray_ips[#xray_ips + 1] = line
			end
		end
	end
	return {
		cidrs = cidrs,
		is_private = is_private,
		xray = xray_ips,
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

local function intervals_to_xray(ivs)
	if not ivs then return nil end
	local parts = {}
	for _, iv in ipairs(ivs) do
		if iv[1] == iv[2] then
			parts[#parts + 1] = tostring(iv[1])
		else
			parts[#parts + 1] = iv[1] .. "-" .. iv[2]
		end
	end
	return #parts > 0 and table.concat(parts, ",") or nil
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
	local macs, hostnames, cidrs, xray_sources = {}, {}, {}, {}
	local is_private = false
	local had_mac = false
	local had_hostname = false
	for _, entry in ipairs(to_array(raw_sources)) do
		for token in entry:gmatch("%S+") do
			token = api.trim(token)
			if token ~= "" and token:sub(1, 1) ~= "#" then
				if token == "geoip:private" or token == "geoip/private" then
					is_private = true
					xray_sources[#xray_sources + 1] = "geoip:private"
				elseif datatypes.macaddr(token) then
					had_mac = true
					if allow_neighbor then
						macs[#macs + 1] = token:lower()
					end
				elseif is_ip_or_cidr(token) then
					cidrs[#cidrs + 1] = token
					xray_sources[#xray_sources + 1] = token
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
		xray = xray_sources,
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

	local inner_fakedns = node.fakedns == "1"
	local base = api.trim(node.ruleset_url_base or DEFAULT_RULESET_BASE)
	if base == "" or base == "local" or base == "auto" then base = OFFICIAL_RULESET_BASE end
	local update_interval = api.trim(node.ruleset_update_interval or DEFAULT_UPDATE_INTERVAL)
	if not update_interval:match("^%d+[smhd]$") then
		update_interval = DEFAULT_UPDATE_INTERVAL
	end
	local gh_proxy = ""
	local use_direct_dl = false

	local is_returnhome = api.is_returnhome_mode()
	local health_url = api.get_probe_url()
	local interval_sec = parse_DurationSeconds(node.health_check_interval, 180)
	if interval_sec < 10 then interval_sec = 10 end
	local health_interval = api.format_go_time(tostring(interval_sec) .. "s", DEFAULT_HEALTH_INTERVAL)
	local idle_sec = math.max(1800, interval_sec * 2)
	local idle_timeout = api.format_go_time(tostring(idle_sec) .. "s", "30m")

	local tolerance = tonumber(node.failback_tolerance)
	if not tolerance or tolerance < 1 or tolerance > 30000 then
		tolerance = DEFAULT_FAILBACK_TOLERANCE
	end
	tolerance = math.floor(tolerance)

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
		local proxy_table = {
			fragment = singbox_settings.fragment == "1",
			record_fragment = singbox_settings.record_fragment == "1",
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
				url = health_url,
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
				tolerance = tolerance,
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

	local default_node_id = get_effective_default_node(node)
	local raw_default_tag = resolve_row_outbound("Default", default_node_id, to_array(node.default_fallback_nodes), node.default_proxy_tag, true) or "direct"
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
			tag = "psw-spl-def",
			outbounds = def_pool,
			default = raw_default_tag,
			interrupt_exist_connections = false,
		})
		default_outbound_tag = "psw-spl-def"
		track_proxy_tag(default_outbound_tag)
	end
	local default_fakedns = (inner_fakedns and node.default_fakedns == "1" and default_outbound_tag ~= "direct" and default_outbound_tag ~= "block")

	-- Rule-set deduplication & registration
	local remote_rs_tags = {}
	local remote_rs_list = {}
	local rs_counter = 0
	local has_remote_rs = false

	local function register_ruleset(raw_val)
		local spec = parse_ruleset_spec(base, raw_val, gh_proxy, use_direct_dl)
		if not spec then return nil, nil end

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
	local primary_phase_rules = {}
	local deferred_geoip_rules = {}
	local covered_dns_geosite = {}

	local tcp_drop_ivs = ctx.redir_port and parse_port_intervals(ctx.tcp_proxy_drop_ports) or nil
	local udp_drop_ivs = ctx.redir_port and parse_port_intervals(ctx.udp_proxy_drop_ports) or nil
	local tcp_drop_inb, udp_drop_inb
	if ctx.tun_mode == "tun_full" then
		tcp_drop_inb = { "psw-tun" }
		udp_drop_inb = { "psw-tun" }
	elseif ctx.tun_mode == "tun_hybrid" then
		tcp_drop_inb = (ctx.tcp_proxy_way == "tproxy") and { "tproxy" } or { "redirect_tcp" }
		udp_drop_inb = { "psw-tun" }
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

	local function append_phase_route_rule(phase_tbl, conds, src_cond, has_filter, inbound_tags, protocols, network, port_list, port_ranges, row_port_ivs, out_tag, is_invert)
		if not is_invert and out_tag ~= "direct" and out_tag ~= "block" and (not inbound_tags or api.is_exist(inbound_tags, "tproxy") or api.is_exist(inbound_tags, "redirect_tcp") or api.is_exist(inbound_tags, "tproxy_udp") or api.is_exist(inbound_tags, "psw-tun")) then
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

	api.uci_foreach_c("simple_shunt_rule", function(r)
		if r.enabled == "0" then return end
		if not r.node or r.node == "" then return end

		local row_label = r.remarks or r[".name"]
		local parsed_srcs = collect_sources(r.sources, true)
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
				if t and t ~= "" and t ~= "direct" and t ~= "block" and t ~= ("psw-rule-" .. r[".name"]) and not rseen[t] then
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
				local rule_sel_tag = "psw-rule-" .. r[".name"]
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
			local spec = parse_ruleset_spec(base, custom_u, gh_proxy, false)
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
					inbound_tags[#inbound_tags + 1] = "psw-tun"
				elseif ctx.tun_mode == "tun_hybrid" then
					inbound_tags[#inbound_tags + 1] = (ctx.tcp_proxy_way == "tproxy") and "tproxy" or "redirect_tcp"
					inbound_tags[#inbound_tags + 1] = "psw-tun"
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
			local spec = parse_ruleset_spec(base, inline_drs, gh_proxy, false)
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
		row_idx = row_idx + 1
		if #primary_conds > 0 then
			append_phase_route_rule(primary_phase_rules, primary_conds, src_cond, has_filter, inbound_tags, protocols, network, port_list, port_ranges, row_port_ivs, out_tag, is_invert)
		end
		if #deferred_conds > 0 then
			append_phase_route_rule(deferred_geoip_rules, deferred_conds, src_cond, has_filter, inbound_tags, protocols, network, port_list, port_ranges, row_port_ivs, out_tag, false)
		end
		if #primary_conds == 0 and #deferred_conds == 0 and (has_filter or has_source) then
			append_phase_route_rule(primary_phase_rules, {}, src_cond, has_filter, inbound_tags, protocols, network, port_list, port_ranges, row_port_ivs, out_tag, is_invert)
		end

		-- Register ordered DNS rules for domain/geosite conditions (guard device/inbound/port-scoped rules against polluting global DNS)
		if not inbound_tags and not protocols and not port_list and not port_ranges and not (has_source and (out_tag == "direct" or out_tag == "block")) then
			local row_fakedns = (not has_source and inner_fakedns and r.fakedns == "1" and out_tag ~= "direct" and out_tag ~= "block") or nil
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

	-- Prevent overseas pages from harvesting real China WAN IPv4 via domestic public STUN (3478/5349) while keeping WebRTC calls intact
	if not is_returnhome and (api.uci_get_c("@global_forwarding[0]", "webrtc_leak_guard") or "1") == "1"
		and default_outbound_tag and default_outbound_tag ~= "direct" and default_outbound_tag ~= "block" then
		table.insert(rules, {
			network = { "udp" },
			port = { 3478, 5349 },
			action = "route",
			outbound = default_outbound_tag,
		})
	end

	for _, pr in ipairs(primary_phase_rules) do
		table.insert(rules, pr)
	end
	for _, dr in ipairs(deferred_geoip_rules) do
		table.insert(rules, dr)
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

	-- Domestic DNS fallback (Outbound mode only): automatically follows Mainland IP Acceleration / routing preset when default outbound is a proxy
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
				rs_entry.url = rewrite_direct_ruleset_url(rs_entry.url, gh_proxy)
			end
			rs_entry.http_client = is_direct_dl and "direct_http_client" or "remote_http_client"
		end
	end

	return {
		default_outbound_tag = final_outbound_tag,
		default_fakedns = final_fakedns,
		download_detour_tag = is_returnhome and "direct" or ((download_detour_tag ~= "direct") and download_detour_tag or nil),
		has_remote_rs = has_remote_rs,
	}
end

-- Build Xray configuration structures for Simple Shunt
function build_xray_simple(ctx)
	local node = ctx.node
	local flag = ctx.flag
	local outbounds = ctx.outbounds
	local balancers = ctx.balancers
	local rules = ctx.rules
	local dns_domain_rules = ctx.dns_domain_rules
	local get_node_by_id = ctx.get_node_by_id
	local gen_outbound_get_tag = ctx.gen_outbound_get_tag
	local gen_loopback = ctx.gen_loopback
	local xray_settings = ctx.xray_settings or {}

	local inner_fakedns = node.fakedns == "1"
	local is_returnhome = api.is_returnhome_mode()
	local health_url = api.get_probe_url()
	local interval_sec = parse_DurationSeconds(node.health_check_interval, 180)
	if interval_sec < 10 then interval_sec = 10 end
	local health_interval = api.format_go_time(tostring(interval_sec) .. "s", DEFAULT_HEALTH_INTERVAL)

	local member_tag_cache = {}
	local member_count = 0
	local group_tag_cache = {}
	local group_count = 0
	local need_observatory = false
	local obs_selectors = { "spln-" }
	local obs_selector_seen = { ["spln-"] = true }

	local function track_obs_tag(tag)
		if tag and tag:sub(1, 5) ~= "spln-" and not obs_selector_seen[tag] then
			obs_selector_seen[tag] = true
			obs_selectors[#obs_selectors + 1] = tag
		end
	end

	local function ensure_node_tag(nid, preproxy_id)
		if not nid or nid == "" or nid == "nil" then return nil end
		local ncfg = get_node_by_id(nid)
		if not ncfg then return nil end

		local cache_key = nid .. "|" .. (preproxy_id or "")
		if member_tag_cache[cache_key] then
			return member_tag_cache[cache_key]
		end

		member_count = member_count + 1
		local proxy_table = {
			fragment = xray_settings.fragment == "1",
			noise = xray_settings.noise == "1",
		}
		if preproxy_id and preproxy_id ~= "" and preproxy_id ~= nid and get_node_by_id(preproxy_id) then
			proxy_table.chain_proxy = "2"
			proxy_table.to_node = nid
			local pre_tag = string.format("splp-%d-%s", member_count, preproxy_id)
			local out_tag = gen_outbound_get_tag(flag, preproxy_id, pre_tag, proxy_table)
			member_tag_cache[cache_key] = out_tag
			track_obs_tag(out_tag)
			return out_tag
		end

		local base_tag = string.format("spln-%d-%s", member_count, nid)
		local out_tag = gen_outbound_get_tag(flag, nid, base_tag, proxy_table)
		member_tag_cache[cache_key] = out_tag
		track_obs_tag(out_tag)
		return out_tag
	end

	-- Strict ordered multi-node failover via chained Xray balancers + loopback outbounds
	local function resolve_row_outbound(rule_label, primary_id, fallback_ids, preproxy_id, is_default_row, auto_kw)
		if not primary_id or primary_id == "" then
			return nil
		end
		if primary_id == "_direct" then
			return "direct"
		elseif primary_id == "_blackhole" then
			return "blackhole"
		elseif primary_id == "_default" and not is_default_row then
			return "default"
		elseif primary_id == "_ai_sticky" then
			if is_returnhome then
				return is_default_row and "direct" or "default"
			end
			local ai_ids = api.get_ai_sticky_candidates(8, "xray")
			if #ai_ids == 0 then
				if not ctx.no_run and ctx.run_in_global then
					api.log(string.format("  - [简洁分流] 规则【%s】未检出非港/澳/陆节点，自动回退至默认出站", rule_label))
				end
				return is_default_row and nil or "default"
			end
			local p_first = ai_ids[1]
			local fb_rest = {}
			for i = 2, #ai_ids do fb_rest[#fb_rest + 1] = ai_ids[i] end
			return resolve_row_outbound(rule_label, p_first, fb_rest, preproxy_id, is_default_row)
		elseif api.is_dynamic_shunt_target(primary_id) then
			if is_returnhome then
				return is_default_row and "direct" or "default"
			end
			local dyn_ids = api.get_dynamic_shunt_candidates(primary_id, auto_kw, 10, "xray")
			if #dyn_ids == 0 then
				if not ctx.no_run and ctx.run_in_global then
					api.log(string.format("  - [简洁分流] 规则【%s】动态节点池(%s)暂无匹配节点，自动平滑回退至默认出站", rule_label, primary_id))
				end
				return is_default_row and nil or "default"
			end
			local p_first = dyn_ids[1]
			local fb_rest = {}
			for i = 2, #dyn_ids do fb_rest[#fb_rest + 1] = dyn_ids[i] end
			return resolve_row_outbound(rule_label, p_first, fb_rest, preproxy_id, is_default_row)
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
				return "blackhole"
			end
		end

		if #valid_tags == 1 then
			return valid_tags[1]
		end

		local sig = table.concat(valid_tags, "|")
		if group_tag_cache[sig] then
			return group_tag_cache[sig]
		end

		need_observatory = true
		group_count = group_count + 1
		local gid = group_count

		-- Chain from tail to head so valid_tags[1] -> valid_tags[2] -> ... -> valid_tags[N]
		local next_fallback_tag = valid_tags[#valid_tags]
		for idx = #valid_tags - 1, 1, -1 do
			local bal_tag = string.format("splb-%d-%d", gid, idx)
			local lo_tag = (idx == 1) and string.format("splg-%d", gid) or string.format("splg-%d-%d", gid, idx)
			table.insert(balancers, {
				tag = bal_tag,
				selector = { valid_tags[idx] },
				fallbackTag = next_fallback_tag,
				strategy = { type = "random" },
			})
			local lo_out = gen_loopback(lo_tag, bal_tag)
			table.insert(rules, {
				inboundTag = { lo_out.settings.inboundTag },
				balancerTag = bal_tag,
			})
			next_fallback_tag = lo_out.tag
		end

		group_tag_cache[sig] = next_fallback_tag
		return next_fallback_tag
	end

	local default_node_id = get_effective_default_node(node)
	local default_outbound_tag = resolve_row_outbound("Default", default_node_id, to_array(node.default_fallback_nodes), node.default_proxy_tag, true) or "direct"
	local default_fakedns = (inner_fakedns and node.default_fakedns == "1" and default_outbound_tag ~= "direct" and default_outbound_tag ~= "blackhole")

	local row_idx = 0
	local xray_primary_rules = {}
	local xray_deferred_geoip_rules = {}
	local covered_dns_geosite = {}

	api.uci_foreach_c("simple_shunt_rule", function(r)
		if r.enabled == "0" then return end
		if not r.node or r.node == "" then return end

		local row_label = r.remarks or r[".name"]
		if r.invert == "1" then
			if not ctx.no_run and ctx.run_in_global then
				api.log(string.format("  - [简洁分流] Xray 核心不支持反转匹配，已跳过规则【%s】", row_label))
			end
			return
		end
		local parsed_inb = collect_inbounds(r.inbound)
		local inbound_tags = nil
		if parsed_inb.has_spec then
			inbound_tags = {}
			if parsed_inb.want_tproxy and ctx.redir_port then
				inbound_tags[#inbound_tags + 1] = "tcp_redir"
				inbound_tags[#inbound_tags + 1] = "udp_redir"
			end
			if parsed_inb.want_socks and ctx.local_socks_port then
				inbound_tags[#inbound_tags + 1] = "socks-in"
			end
			if #inbound_tags == 0 then
				return
			end
		end
		local parsed_srcs = collect_sources(r.sources, false)
		if parsed_srcs.had_mac or parsed_srcs.had_hostname then
			if #parsed_srcs.xray == 0 then
				if not ctx.no_run and ctx.run_in_global then
					api.log(string.format("  - [简洁分流] Xray 核心暂不支持按源 MAC / 主机名分流，已跳过规则【%s】", row_label))
				end
				return
			elseif not ctx.no_run and ctx.run_in_global then
				api.log(string.format("  - [简洁分流] Xray 核心暂不支持源 MAC / 主机名，规则【%s】仅匹配其余源 IP", row_label))
			end
		end
		local has_source = (#parsed_srcs.xray > 0)
		local out_tag = resolve_row_outbound(row_label, r.node, to_array(r.fallback_nodes), r.proxy_tag, false, r.auto_keyword)
		if not out_tag then return end
		if out_tag == "default" then
			out_tag = default_outbound_tag
		end

		local domains = {}
		local ips = {}

		local function collect_xray_rs(raw_val)
			local spec = parse_ruleset_spec("local", raw_val)
			if not spec then return end
			if spec.category == "geosite" and spec.name then
				domains[#domains + 1] = "geosite:" .. spec.name
			elseif spec.category == "geoip" and spec.name then
				ips[#ips + 1] = "geoip:" .. spec.name
			elseif not ctx.no_run and ctx.run_in_global then
				api.log(string.format("  - [简洁分流] Xray 核心暂不支持非 Geo 规则集地址，已忽略：%s", raw_val))
			end
		end

		for _, ident in ipairs(to_array(r.rule_sets)) do
			collect_xray_rs(ident)
		end
		for _, custom_u in ipairs(to_array(r.rule_set_urls)) do
			collect_xray_rs(custom_u)
		end

		local parsed_doms = collect_domains(r.domains)
		for _, inline_drs in ipairs(parsed_doms.rulesets) do
			collect_xray_rs(inline_drs)
		end
		for _, d in ipairs(parsed_doms.xray) do
			domains[#domains + 1] = d
		end
		local parsed_ips = collect_ips(r.ip_cidrs)
		for _, inline_irs in ipairs(parsed_ips.rulesets) do
			collect_xray_rs(inline_irs)
		end
		for _, ip in ipairs(parsed_ips.xray) do
			ips[#ips + 1] = ip
		end

		local protocols = nil
		if r.protocol and r.protocol ~= "" then
			protocols = {}
			local p_str = type(r.protocol) == "table" and table.concat(r.protocol, " ") or tostring(r.protocol)
			for w in p_str:gmatch("%S+") do
				protocols[#protocols + 1] = w
			end
			if #protocols == 0 then protocols = nil end
		end

		local port_val = (r.port and api.trim(r.port) ~= "") and api.trim(r.port):gsub(":", "-") or nil
		local net_val = (r.network and r.network ~= "") and r.network or "tcp,udp"

		if #domains == 0 and #ips == 0 and not inbound_tags and not protocols and not port_val and not has_source then
			return
		end

		row_idx = row_idx + 1
		local base_rule = {
			ruleTag = row_label,
			inboundTag = inbound_tags,
			outboundTag = out_tag,
			network = net_val,
			source = has_source and parsed_srcs.xray or nil,
			port = port_val,
			protocol = protocols,
		}

		local xr_tcp_drop = ctx.redir_port and parse_port_intervals(ctx.tcp_proxy_drop_ports) or nil
		local xr_udp_drop = ctx.redir_port and parse_port_intervals(ctx.udp_proxy_drop_ports) or nil
		local row_port_ivs = r.port and parse_port_intervals(r.port) or nil
		local allow_tproxy_drop = (not inbound_tags) or api.is_exist(inbound_tags, "tcp_redir")
		local function push_xray_rule(tbl, r_obj)
			if allow_tproxy_drop and r_obj.outboundTag ~= "direct" and r_obj.outboundTag ~= "blackhole" then
				if xr_tcp_drop and net_val:find("tcp", 1, true) then
					local iv = intersect_port_intervals(row_port_ivs, xr_tcp_drop)
					if iv then
						local dr = api.clone(r_obj)
						dr.ruleTag = dr.ruleTag .. " DropTCP"
						dr.outboundTag = "blackhole"
						dr.inboundTag = { "tcp_redir" }
						dr.network = "tcp"
						dr.port = intervals_to_xray(iv)
						tbl[#tbl + 1] = dr
					end
				end
				if xr_udp_drop and net_val:find("udp", 1, true) then
					local iv = intersect_port_intervals(row_port_ivs, xr_udp_drop)
					if iv then
						local dr = api.clone(r_obj)
						dr.ruleTag = dr.ruleTag .. " DropUDP"
						dr.outboundTag = "blackhole"
						dr.inboundTag = { "udp_redir" }
						dr.network = "udp"
						dr.port = intervals_to_xray(iv)
						tbl[#tbl + 1] = dr
					end
				end
			end
			tbl[#tbl + 1] = r_obj
		end

		local inline_ips, deferred_geoips = {}, {}
		for _, ip_entry in ipairs(ips) do
			if #domains > 0 and ip_entry:find("^geoip:") then
				deferred_geoips[#deferred_geoips + 1] = ip_entry
			else
				inline_ips[#inline_ips + 1] = ip_entry
			end
		end

		if #inline_ips > 0 then
			local ip_rule = api.clone(base_rule)
			ip_rule.ruleTag = ip_rule.ruleTag .. " IP"
			ip_rule.ip = inline_ips
			push_xray_rule(xray_primary_rules, ip_rule)
		end

		if #domains > 0 then
			local d_rule = api.clone(base_rule)
			d_rule.ruleTag = d_rule.ruleTag .. " Domains"
			d_rule.domains = domains
			push_xray_rule(xray_primary_rules, d_rule)

			if not inbound_tags and not protocols and not port_val and not (has_source and (out_tag == "direct" or out_tag == "blackhole")) then
				table.insert(dns_domain_rules, {
					shunt_rule_name = "spl-" .. row_idx,
					outboundTag = out_tag,
					domain = api.clone(domains),
					fakedns = (not has_source and inner_fakedns and r.fakedns == "1" and out_tag ~= "direct" and out_tag ~= "blackhole") or nil,
				})
				if not has_source then
					for _, dom_entry in ipairs(domains) do
						local gname = dom_entry:match("^geosite:(.+)$")
						if gname then
							covered_dns_geosite[gname:lower()] = true
						end
					end
			end
			end
		end

		if #deferred_geoips > 0 then
			local g_rule = api.clone(base_rule)
			g_rule.ruleTag = g_rule.ruleTag .. " GeoIP"
			g_rule.ip = deferred_geoips
			push_xray_rule(xray_deferred_geoip_rules, g_rule)
		end

		if #domains == 0 and #ips == 0 then
			push_xray_rule(xray_primary_rules, base_rule)
		end
	end)

	if not is_returnhome and (api.uci_get_c("@global_forwarding[0]", "webrtc_leak_guard") or "1") == "1"
		and default_outbound_tag and default_outbound_tag ~= "direct" and default_outbound_tag ~= "blackhole" then
		table.insert(rules, {
			type = "field",
			network = "udp",
			port = "3478,5349",
			outboundTag = default_outbound_tag,
		})
	end

	for _, pr in ipairs(xray_primary_rules) do
		table.insert(rules, pr)
	end
	for _, gr in ipairs(xray_deferred_geoip_rules) do
		table.insert(rules, gr)
	end
	local final_outbound_tag = is_returnhome and "direct" or default_outbound_tag
	local final_fakedns = (not is_returnhome) and default_fakedns or false

	if ctx.redir_port and final_outbound_tag ~= "direct" and final_outbound_tag ~= "blackhole" then
		local xr_tcp_final = intervals_to_xray(parse_port_intervals(ctx.tcp_proxy_drop_ports))
		local xr_udp_final = intervals_to_xray(parse_port_intervals(ctx.udp_proxy_drop_ports))
		if xr_tcp_final then
			table.insert(rules, {
				ruleTag = "default DropTCP",
				outboundTag = "blackhole",
				inboundTag = { "tcp_redir" },
				network = "tcp",
				port = xr_tcp_final,
			})
		end
		if xr_udp_final then
			table.insert(rules, {
				ruleTag = "default DropUDP",
				outboundTag = "blackhole",
				inboundTag = { "udp_redir" },
				network = "udp",
				port = xr_udp_final,
			})
		end
	end

	if is_cn_dns_fallback_enabled(node) and final_outbound_tag ~= "direct" and final_outbound_tag ~= "blackhole" then
		local cn_doms = {}
		if not covered_dns_geosite["geolocation-cn"] then
			cn_doms[#cn_doms + 1] = "geosite:geolocation-cn"
		end
		if not covered_dns_geosite["cn"] then
			cn_doms[#cn_doms + 1] = "geosite:cn"
		end
		if #cn_doms > 0 then
			table.insert(dns_domain_rules, {
				shunt_rule_name = "spl-cn-fallback",
				outboundTag = "direct",
				domain = cn_doms,
			})
		end
	end

	return {
		default_outbound_tag = final_outbound_tag,
		default_fakedns = final_fakedns,
		need_observatory = need_observatory,
		obs_selectors = obs_selectors,
		health_url = health_url,
		health_interval = health_interval,
	}
end

-- Ensure Global Singleton 'simpleshunt' exists and matches an installed core
function ensure_singleton_shunt()
	local uci = api.uci
	local cfg = api.c_config
	local changed = false
	local has_sb = api.finded_com("sing-box")
	local has_xr = api.finded_com("xray")
	local fallback_core = (has_sb and "sing-box") or (has_xr and "Xray") or "sing-box"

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
		uci:set(cfg, SINGLETON_ID, "simple_takeover", "1")
		uci:set(cfg, SINGLETON_ID, "simple_kernel_bypass", "auto")
		uci:set(cfg, SINGLETON_ID, "health_check_interval", DEFAULT_HEALTH_INTERVAL)
		uci:set(cfg, SINGLETON_ID, "failback_tolerance", tostring(DEFAULT_FAILBACK_TOLERANCE))
		uci:set(cfg, SINGLETON_ID, "ruleset_url_base", DEFAULT_RULESET_BASE)
		uci:set(cfg, SINGLETON_ID, "ruleset_update_interval", DEFAULT_UPDATE_INTERVAL)
		changed = true
	else
		if spl.protocol ~= "_shunt" then uci:set(cfg, SINGLETON_ID, "protocol", "_shunt"); changed = true end
		if spl.shunt_mode ~= "simple" then uci:set(cfg, SINGLETON_ID, "shunt_mode", "simple"); changed = true end
		if spl.remarks ~= "简洁分流" then uci:set(cfg, SINGLETON_ID, "remarks", "简洁分流"); changed = true end
	end

	local cur_type = uci:get(cfg, SINGLETON_ID, "type") or fallback_core
	if cur_type == "sing-box" and not has_sb and has_xr then
		uci:set(cfg, SINGLETON_ID, "type", "Xray")
		changed = true
	elseif cur_type == "Xray" and not has_xr and has_sb then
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
	return SINGLETON_ID, changed
end
