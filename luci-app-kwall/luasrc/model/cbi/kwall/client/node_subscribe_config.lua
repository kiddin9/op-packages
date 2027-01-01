local api = require "luci.kwall.api"
api.set_default_cbi()

local has_nonempty_list = api.has_nonempty_list
local compute_filter_mode = api.compute_sub_filter_mode
local s, o, o1, o2, o3

local m = Map()
m.redirect = api.url("node_list") .. "?tab=overview"

if not arg[1] or not m:get(arg[1]) then
	luci.http.redirect(m.redirect)
	return m
end

m:appendTemplate("/cbi/nodes_listvalue_com")

local nodes_table = {}
for _, e in ipairs(api.get_valid_nodes()) do
	if e.node_type == "normal" then
		nodes_table[#nodes_table + 1] = {
			id = e[".name"],
			remark = e["remark"],
			type = e["type"],
			add_mode = e["add_mode"],
			chain_proxy = e["chain_proxy"],
			group = e["group"]
		}
	end
end

s = m:section(NamedSection, arg[1])
s.addremove = false
s.dynamic = false

-- [[ 1. Primary Subscription Fields ]] --
o = s:option(Value, "remark", translate("Subscribe Remark"))
o.rmempty = false
o.validate = function(self, value, section)
	value = api.trim(value)
	if value == "" then
		return nil, translate("Remark cannot be empty.")
	end
	local duplicate = false
	m:foreach("subscribe_list", function(e)
		if e[".name"] ~= section and e["remark"] and e["remark"]:lower() == value:lower() then
			duplicate = true
			return false
		end
	end)
	if duplicate or value:lower() == "default" then
		return nil, translate("This remark already exists, please change a new remark.")
	end
	return value
end
o.write = function(self, section, value)
	local old = m:get(section, self.option) or ""
	if old ~= "" and old ~= value then
		api.sync_renamed_sub_group(old, value, self.map)
	end
	return Value.write(self, section, value)
end

o = s:option(TextValue, "url", translate("Subscribe URL"))
o.rows = 4
o.rmempty = false
o.validate = function(self, value)
	local v = tostring(value or ""):gsub("%s+", ""):gsub("%z", "")
	if v == "" then
		return nil, translate("Subscribe URL cannot be empty.")
	end
	if v:lower():find("^clash://") or v:lower():find("^sing%-box://") then
		local q_url = v:match("[?&]url=([^&#]+)")
		if q_url and api.UrlDecode then
			local dec = api.trim(api.UrlDecode(q_url) or "")
			if dec ~= "" then v = dec end
		end
	end
	if not v:lower():match("^https?://%S+$") then
		return nil, translate("Subscribe URL must start with http:// or https://.")
	end
	return v
end

o = s:option(DummyValue, "_quick_sub_now", translate("Quick Action"))
o.rawhtml = true
o.cfgvalue = function(self, section)
	local last_ts = tonumber(self.map:get(section, "last_update"))
	local last_st = tostring(self.map:get(section, "last_status") or "")
	local st_badge
	if last_ts and last_ts > 0 then
		local is_fail = (last_st == "fail")
		local full_t = os.date("%Y-%m-%d %H:%M:%S", last_ts)
		local st_desc = is_fail and translate("Fetch failed")
			or ((last_st == "unchanged") and translate("Nodes unchanged") or translate("Updated successfully"))
		local cls = is_fail and "pw-subcfg-last is-fail" or "pw-subcfg-last"
		st_badge = string.format('<span class="%s">%s: %s (%s)</span>',
			cls, api.pcdata(translate("Last Update")), api.pcdata(full_t), api.pcdata(st_desc))
	else
		st_badge = string.format('<span class="pw-subcfg-last is-muted">%s: %s</span>',
			api.pcdata(translate("Last Update")), api.pcdata(translate("Never updated")))
	end
	return string.format([[
		<style>
			.pw-subcfg-last { display:inline-block; margin-left:8px; padding:2px 9px; border-radius:999px; font-size:12px; background:rgba(22,163,74,0.12); color:#15803d; vertical-align:middle; }
			.pw-subcfg-last.is-fail { background:rgba(239,68,68,0.13); color:#dc2626; font-weight:600; }
			.pw-subcfg-last.is-muted { background:rgba(100,116,139,0.13); color:#64748b; }
			html[data-darkmode="true"] .pw-subcfg-last, html[data-pw-dark="1"] .pw-subcfg-last { background:rgba(74,222,128,0.18); color:#4ade80; }
			html[data-darkmode="true"] .pw-subcfg-last.is-fail, html[data-pw-dark="1"] .pw-subcfg-last.is-fail { background:rgba(248,113,113,0.22); color:#f87171; }
			html[data-darkmode="true"] .pw-subcfg-last.is-muted, html[data-pw-dark="1"] .pw-subcfg-last.is-muted { background:rgba(148,163,184,0.18); color:#cbd5e1; }
		</style>
		<div style="display:flex;flex-wrap:wrap;align-items:center;gap:6px;">
			<input type="button" class="btn cbi-button cbi-button-apply" onclick="ManualSubscribe('%s', this)" value="%s" />
			%s
		</div>
		<div style="margin-top:4px;font-size:12px;opacity:0.75;">%s</div>
	]], section, translate("Save & Subscribe Now"), st_badge, translate("Directly save Remark & URL above and fetch subscription nodes immediately."))
end

-- [[ 2. Auto-Update Schedule (4-Tier Native Crond + Smart Post-Boot Overdue Catch-Up) ]] --
o = s:option(ListValue, "update_week_mode", translate("Auto Update Mode"),
	translate("Automatically catches up overdue scheduled subscriptions 60s after boot once network and clock are ready."))
o:value("", translate("Disable"))
o:value("7", translate("Daily (Recommended)"))
o:value("1", translate("Weekly (Every Monday)"))
o:value("8", translate("Fixed Interval"))
o.default = "7"
o.forcewrite = true
o.cfgvalue = function(self, section)
	local v = self.map:get(section, self.option)
	return (v == "7" or v == "1" or v == "8") and v or ""
end

o = s:option(Value, "update_time_mode", translate("Update Time"),
	translate("Recommended 03:00–05:30 off-peak sync; skips proxy reload automatically when nodes are unchanged."))
o:value("04:30", "04:30 (" .. translate("Recommended") .. ")")
o:value("03:30", "03:30")
o:value("05:30", "05:30")
o:value("06:30", "06:30")
o:value("07:30", "07:30")
o:value("12:30", "12:30")
o:value("23:30", "23:30")
o.default = "04:30"
o.placeholder = "04:30"
o.datatype = "timehhmm"
o.rmempty = false
o.forcewrite = true
o:depends("update_week_mode", "7")
o:depends("update_week_mode", "1")
api.preserve_when_hidden(o, "update_week_mode", { "7", "1" })
o.cfgvalue = function(self, section)
	local v = api.trim(tostring(self.map:get(section, self.option) or ""))
	return (v ~= "") and v or "04:30"
end
o.validate = function(self, value)
	local norm = api.normalize_net_token(value or "", "nospace")
	local hh, mm = norm:match("^(%d%d?):(%d%d)$")
	local hn, mn = tonumber(hh), tonumber(mm)
	if not hn or not mn or hn < 0 or hn > 23 or mn < 0 or mn > 59 then
		return nil, translate("Invalid Update Time (expected HH:MM, e.g. 04:30).")
	end
	return string.format("%02d:%02d", hn, mn)
end

o = s:option(ListValue, "update_interval_mode", translate("Update Interval"))
o:value("3", translate("Every 3 hours"))
o:value("6", translate("Every 6 hours"))
o:value("12", translate("Every 12 hours"))
o.default = "12"
o.forcewrite = true
o:depends("update_week_mode", "8")
api.preserve_when_hidden(o, "update_week_mode", "8")
o.cfgvalue = function(self, section)
	local v = tostring(self.map:get(section, self.option) or "")
	return (v == "3" or v == "6" or v == "12") and v or "12"
end

o = s:option(ListValue, "post_update_workflow", translate("Post-Update Automated Workflow"),
	translate("Run single-process batch URL test, sort by real latency, or clean dead nodes automatically after updating this subscription."))
o.default = "global"
o:value("global", translate("Follow Global Workflow Setting"))
o:value("1", translate("Auto URL Test & Sort Fastest-First (Sink Timeouts Safely)"))
o:value("0", translate("Update Nodes Only"))
o:value("2", translate("Auto URL Test, Clean Timed-Out Nodes (70% Outage Circuit-Breaker) & Sort"))

-- [[ 3. Per-Subscription Keyword Filter ]] --
o = s:option(ListValue, "_sub_filter_scope", translate("Keyword Filter"))
o.default = "global"
o:value("global", translate("Use global config"))
o:value("custom", translate("Custom Filter for This Subscription"))
o.cfgvalue = function(self, section)
	local fm = m:get(section, "filter_keyword_mode") or "5"
	return (fm == "5" or fm == "") and "global" or "custom"
end
o.write = function(self, section, value)
	if value ~= self:cfgvalue(section) then self.map.changed = true end
end
o.remove = function() end

o = s:option(DynamicList, "filter_discard_list", translate("Exclude Node Keywords"))
o:depends("_sub_filter_scope", "custom")
api.preserve_when_hidden(o, "_sub_filter_scope", "custom")

o = s:option(DynamicList, "filter_keep_list", translate("Keep Only Keywords (Whitelist)"))
o:depends("_sub_filter_scope", "custom")
api.preserve_when_hidden(o, "_sub_filter_scope", "custom")

o = s:option(Value, "country_filter", translate("Structured Region Filter (ISO Codes)"),
	translate("Optional compact region rule: e.g. 'HK,JP,SG' keeps only those regions, while '!RU,!IN' excludes specific regions regardless of keyword mode."))
o.placeholder = "HK,JP,SG,!RU"
o.validate = function(self, value)
	local v = api.normalize_net_token(value or "", "nospace"):upper()
	if v == "" then return "" end
	local toks = {}
	for tok in v:gmatch("[^,%s;|]+") do
		local pfx = (tok:sub(1, 1) == "!" or tok:sub(1, 1) == "-") and "!" or ""
		local cc = (pfx ~= "") and tok:sub(2) or tok
		if not cc:match("^[A-Z][A-Z]$") then
			return nil, translate("Region filter must use 2-letter ISO codes separated by commas (e.g. HK,JP,!RU).")
		end
		toks[#toks + 1] = pfx .. cc
	end
	return table.concat(toks, ",")
end

o = s:option(ListValue, "filter_protocol_mode", translate("Protocol Type Filter"),
	translate("Filter subscription nodes by proxy protocol (e.g. keep only modern VLESS / Hysteria2 / TUIC / AnyTLS or exclude legacy SSR / VMess)."))
o.default = "0"
o:value("0", translate("Keep All Protocols (Default)"))
o:value("keep", translate("Whitelist: Keep Only Selected Protocols"))
o:value("discard", translate("Blacklist: Exclude Selected Protocols"))

o = s:option(DynamicList, "filter_protocol_list", translate("Selected Protocol Types"))
o:value("vless", "VLESS")
o:value("hysteria2", "Hysteria2")
o:value("tuic", "TUIC")
o:value("anytls", "AnyTLS")
o:value("trojan", "Trojan")
o:value("ss", "Shadowsocks (SS)")
o:value("vmess", "VMess")
o:value("wireguard", "WireGuard / WARP")
o:value("naive", "NaiveProxy")
o:value("ssr", "ShadowsocksR (SSR)")
o:value("socks", "SOCKS5")
o:value("http", "HTTP")
o:depends("filter_protocol_mode", "keep")
o:depends("filter_protocol_mode", "discard")
o.pw_validate_empty = true
api.preserve_when_hidden(o, "filter_protocol_mode", { "keep", "discard" })
o.validate = function(self, value, section)
	local arr = type(value) == "table" and value or { value }
	local out, seen = {}, {}
	for _, item in ipairs(arr) do
		local k = api.normalize_node_proto_key and api.normalize_node_proto_key(item) or api.trim(tostring(item or "")):lower()
		if k ~= "" then
			if not k:match("^[a-z0-9_%-]+$") then
				return nil, translate("Invalid protocol identifier.")
			end
			if not seen[k] then
				seen[k] = true
				out[#out + 1] = k
			end
		end
	end
	local fpm = s.fields["filter_protocol_mode"] and s.fields["filter_protocol_mode"]:formvalue(section) or "0"
	if (fpm == "keep" or fpm == "discard") and #out == 0 then
		return nil, translate("Please select at least one protocol type.")
	end
	return out
end

o = s:option(Value, "remark_prefix", translate("Node Remark Prefix"),
	translate("Idempotently prepend a tag (e.g. '[Primary] ' or 'AirportA·') to nodes from this subscription without changing node IDs, breaking pinned shunt rules, or polluting automatic region pools."))
o.placeholder = "[Primary] "
o.cfgvalue = function(self, section)
	return api.sanitize_sub_remark_prefix and api.sanitize_sub_remark_prefix(self.map:get(section, self.option) or "") or (self.map:get(section, self.option) or "")
end
o.write = function(self, section, value)
	local pfx = api.sanitize_sub_remark_prefix and api.sanitize_sub_remark_prefix(value or "") or api.trim(tostring(value or ""))
	if pfx == "" then
		return self.map:del(section, self.option)
	end
	return self.map:set(section, self.option, pfx)
end

-- [[ 4. Collapsible Advanced Subscription Options (Streamlined 4 Core Controls) ]] --
local adv_fields = {
	"access_mode", "user_agent",
	"homepage_url", "info_url", "custom_headers",
	"chain_proxy", "preproxy_node", "to_node", "outbound_iface",
	"singbox_flag", "sub_auto_dns", "allowInsecure"
}
local adv_fields_js = '["' .. table.concat(adv_fields, '","') .. '"]'

o = s:option(DummyValue, "_sub_adv_collapse", translate("Advanced Options"))
o.rawhtml = true
o.cfgvalue = function(self, section)
	local raw_ua = m:get(section, "user_agent") or ""
	local has_custom_adv = ((m:get(section, "chain_proxy") or "") ~= "")
		or ((m:get(section, "access_mode") or "") ~= "")
		or (raw_ua ~= "")
		or ((m:get(section, "sub_auto_dns") or "1") == "0")
		or ((m:get(section, "singbox_flag") or "0") == "1")
		or ((m:get(section, "homepage_url") or "") ~= "")
		or ((m:get(section, "info_url") or "") ~= "")
		or has_nonempty_list(m:get(section, "custom_headers"))
		or ((m:get(section, "allowInsecure") or "0") == "1")
	return string.format([[
		<button type="button" class="btn cbi-button cbi-button-neutral pw-collapse-btn" id="pw_btn_sub_cfg_adv"
			onclick='window.pwToggleCollapsible("pw_btn_sub_cfg_adv", %s)'
			data-show-text="%s" data-hide-text="%s">%s ▾</button>
		<div class="cbi-value-description">%s</div>
		<script type="text/javascript">
			document.addEventListener("DOMContentLoaded", function() {
				if (window.pwInitCollapsibleGroup) {
					window.pwInitCollapsibleGroup("pw_btn_sub_cfg_adv", %s, %s);
				}
			});
		</script>
	]],
	adv_fields_js,
	translate("Show Advanced Connection & Chain Options"),
	translate("Hide Advanced Connection & Chain Options"),
	translate("Show Advanced Connection & Chain Options"),
	translate("Configure subscription fetch channel/UA, batch chain proxy, or TLS certificate verification."),
	adv_fields_js,
	has_custom_adv and "false" or "true")
end

o = s:option(ListValue, "access_mode", translate("Subscribe URL Access Method"))
o.default = ""
o:value("", translate("Auto"))
o:value("direct", translate("Direct Connection"))
o:value("proxy", translate("Proxy"))

local sb_ua_ver = api.normalize_version(api.get_app_version("sing-box"))
if sb_ua_ver == "" then sb_ua_ver = "1.14.10" end
o = s:option(Value, "user_agent", translate("User-Agent"), translate("Leave blank to auto-negotiate modern Clash.Meta / Mihomo with automatic v2rayN fallback (Recommended)."))
o.default = ""
o:value("", translate("Auto (Clash.Meta Preferred, Recommended)"))
o:value("clash.meta", "Clash.Meta (Mihomo)")
o:value("v2rayN/9.99", "v2rayN")
o:value("sing-box " .. sb_ua_ver, "sing-box")
o.cfgvalue = function(self, section)
	return api.trim(tostring(self.map:get(section, self.option) or ""))
end
o.write = function(self, section, value)
	value = api.trim(tostring(value or ""))
	if value == "" then
		return self.map:del(section, self.option)
	end
	return Value.write(self, section, value)
end
o.remove = function(self, section)
	return self.map:del(section, self.option)
end

o = s:option(Value, "homepage_url", translate("Provider Portal / Official Website"),
	translate("Optional HTTP(S) portal URL shown as a 1-click shortcut on subscription cards."))
o.placeholder = "https://panel.example.com"
o.validate = function(self, value)
	local v = api.trim(tostring(value or ""))
	if v == "" then return "" end
	if not v:match("^https?://%S+$") then
		return nil, translate("Must be a valid HTTP(S) URL.")
	end
	return v:gsub("[\r\n%z]+", "")
end

o = s:option(Value, "info_url", translate("Subscription Quota Info URL"),
	translate("Optional original airport URL used solely to read Subscription-Userinfo traffic/expiry headers when your main URL passes through Sub-Store or a converter."))
o.placeholder = "https://..."
o.validate = function(self, value)
	local v = api.trim(tostring(value or ""))
	if v == "" then return "" end
	if not v:match("^https?://%S+$") then
		return nil, translate("Quota Info URL must start with http:// or https://.")
	end
	return v:gsub("[\r\n%z]+", "")
end

o = s:option(DynamicList, "custom_headers", translate("Custom HTTP Headers"),
	translate("Optional HTTP request headers (Header-Name: Value) for Cloudflare Access, Bearer Token, or private Sub-Store gateway authentication."))
o.placeholder = "Authorization: Bearer <token>"
o.validate = function(self, value)
	local items = (type(value) == "table") and value or { value }
	local out = {}
	for _, raw in ipairs(items) do
		local v = api.trim(tostring(raw or "")):gsub("[\r\n%z]+", "")
		if v ~= "" then
			local hn, hv = v:match("^([A-Za-z0-9%-_]+)%s*:%s*(.+)$")
			if not hn or not hv or api.trim(hv) == "" then
				return nil, translate("Invalid HTTP header format (expected 'Header-Name: Value').")
			end
			local hl = hn:lower()
			if hl == "host" or hl == "content-length" or hl == "transfer-encoding" then
				return nil, translate("Restricted hop-by-hop header name is not allowed.")
			end
			out[#out + 1] = hn .. ": " .. api.trim(hv)
		end
	end
	return (type(value) == "table") and out or (out[1] or "")
end

o = s:option(ListValue, "chain_proxy", translate("Chain Proxy"))
o:value("", translate("Close(Not use)"))
o:value("1", translate("Preproxy Node"))
o:value("2", translate("Landing Node"))
if api.is_singbox_extended() and (api.get_singbox_tags() or ""):find("with_wireguard", 1, true) then
	o:value("warp", translate("Cloudflare WARP Clean Exit (Zero-Config Anti-Redirect)"))
end
o:value("3", translate("Outbound Interface"))

local descrStr = "Chained proxy works with Sing-Box nodes.<br>"
descrStr = descrStr .. "You can only use manual or imported nodes as chained nodes."
descrStr = translate(descrStr) .. "<br>" .. translate("Only support a layer of proxy.")

o1 = s:option(ListValue, "preproxy_node", translate("Preproxy Node"))
o1:depends({ ["chain_proxy"] = "1" })
o1.rmempty = false
o1.description = descrStr
o1.template = m:template_path("/cbi/nodes_listvalue")
o1:value("", "-- " .. translate("Please choose") .. " --")
o1.group = { "" }
o1.validate = function(self, value)
	local v = api.trim(tostring(value or ""))
	if v == "" or not m:get(v) then
		return nil, translate("Select a valid Preproxy Node.")
	end
	return v
end

o2 = s:option(ListValue, "to_node", translate("Landing Node"))
o2:depends({ ["chain_proxy"] = "2" })
o2.rmempty = false
o2.description = descrStr
o2.template = m:template_path("/cbi/nodes_listvalue")
o2:value("", "-- " .. translate("Please choose") .. " --")
o2.group = { "" }
o2.validate = function(self, value)
	local v = api.trim(tostring(value or ""))
	if v == "" or not m:get(v) then
		return nil, translate("Select a valid Landing Node.")
	end
	return v
end

o3 = s:option(Value, "outbound_iface", translate("Outbound Interface"))
o3:depends({ ["chain_proxy"] = "3" })
o3.rmempty = false
o3.placeholder = "pppoe-wan / eth1"
local iface = api.get_network_devices()
for _, d in ipairs(iface) do
	o3:value(d.name, d.label)
end
o3.validate = function(self, value)
	local v = api.trim(tostring(value or ""))
	if v == "" or not v:match("^[%w%.%_%-:]+$") then
		return nil, translate("Select or enter a valid outbound interface name.")
	end
	return v
end

for _, v in pairs(nodes_table) do
	if v.type == "sing-box" and (not v.chain_proxy or v.chain_proxy == "") and v.add_mode ~= "2" then
		o1:value(v.id, v.remark)
		o1.group[#o1.group + 1] = (v.group and v.group ~= "") and v.group or translate("default")
		o2:value(v.id, v.remark)
		o2.group[#o2.group + 1] = (v.group and v.group ~= "") and v.group or translate("default")
	end
end

o = s:option(Flag, "singbox_flag", translate("Auto Append Sing-Box Parameter (?flag=singbox)"),
	translate("Dynamically negotiate full modern Sing-Box protocol nodes (e.g. AnyTLS / Hysteria2 / VLESS Reality) without modifying your saved URL; automatically falls back to the raw URL if the provider rejects extra query parameters."))
o.default = "0"
o.rmempty = false

o = s:option(Flag, "sub_auto_dns", translate("Subscription Exclusive DNS"),
	translate("Automatically use airport-specific DNS from Clash / Sing-Box subscriptions solely to resolve this subscription's node domains (generic public DNS servers are ignored)."))
o.default = "1"
o.rmempty = false

o = s:option(Flag, "allowInsecure", translate("allowInsecure"))
o.default = "0"
o.rmempty = false
o.description = translate("Whether unsafe connections are allowed. When checked, Certificate validation will be skipped.")

function m.on_before_save(self)
	self:del(arg[1], "md5")
	local scope_f = s.fields["_sub_filter_scope"]
	local scope_val = scope_f and scope_f:formvalue(arg[1]) or "global"
	if scope_val == "global" then
		self:set(arg[1], "filter_keyword_mode", "5")
	else
		local d_val = self:get(arg[1], "filter_discard_list")
		local k_val = self:get(arg[1], "filter_keep_list")
		self:set(arg[1], "filter_keyword_mode", compute_filter_mode(d_val, k_val))
	end
end

m:appendTemplate("/node_subscribe/js")

return api.return_map(m)
