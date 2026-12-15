local api = require "luci.passwall.api"
local http = require "luci.http"
local xml = require "luci.xml"
local fs = api.fs
local datatypes = api.datatypes
local has_xray = api.finded_com("xray")
local has_singbox = api.finded_com("sing-box")
local rule_dir = string.format("/etc/%s/rules/", api.appname)

local DEFAULT_RULE_SOURCES = {
	gfwlist_url = {
		"https://github.com/Loyalsoldier/v2ray-rules-dat/releases/latest/download/gfw.txt",
	},
	chnroute_url = {
		"https://ispip.clang.cn/all_cn.txt",
		"https://raw.githubusercontent.com/gaoyifan/china-operator-ip/ip-lists/china.txt",
	},
	chnroute6_url = {
		"https://ispip.clang.cn/all_cn_ipv6.txt",
		"https://raw.githubusercontent.com/gaoyifan/china-operator-ip/ip-lists/china6.txt",
	},
	chnlist_url = {
		"https://github.com/Loyalsoldier/v2ray-rules-dat/releases/latest/download/china-list.txt",
		"https://github.com/Loyalsoldier/v2ray-rules-dat/releases/latest/download/apple-cn.txt",
	},
	geosite_url = "https://github.com/Loyalsoldier/v2ray-rules-dat/releases/latest/download/geosite.dat",
	geoip_url = "https://github.com/Loyalsoldier/geoip/releases/latest/download/geoip.dat",
}

api.set_default_cbi()

m = Map()

local function clean_text(text)
	if not text then return "" end
	local nbsp = string.char(0xC2, 0xA0)
	local fullwidth_space = string.char(0xE3, 0x80, 0x80)
	return text
		:gsub("\t", " ")
		:gsub(nbsp, " ")
		:gsub(fullwidth_space, " ")
		:gsub("^%s+", "")
		:gsub("%s+$", "\n")
		:gsub("\r\n", "\n")
		:gsub("[ \t]*\n[ \t]*", "\n")
end

local function normalize_domain_text(value)
	local out, seen = {}, {}
	value = clean_text(value)
	for raw in value:gmatch("[^\r\n]+") do
		local line = api.trim(raw)
		if line ~= "" then
			if line:sub(1, 1) == "#" then
				out[#out + 1] = line
			else
				line = api.sanitize_domain_entry(line)
				if line ~= "" and not seen[line] then
					seen[line] = true
					out[#out + 1] = line
				end
			end
		end
	end
	return table.concat(out, "\n"), out
end

local function validate_domain_lines(self, value)
	local norm, hosts = normalize_domain_text(value)
	for _, host in ipairs(hosts) do
		if host ~= "" and not host:find("^#") and not host:find("^geosite:") and not host:find("^regexp:") and not host:find("^keyword:") then
			local check_h = host
			if check_h:find("^full:") then
				check_h = api.trim(check_h:sub(6))
			elseif check_h:find("^domain:") then
				check_h = api.trim(check_h:sub(8)):gsub("^%.+", "")
			end
			if check_h == "" or not datatypes.hostname(check_h) then
				return nil, host .. " " .. translate("Not valid domain name, please re-enter!")
			end
		end
	end
	return norm
end

local function validate_ip_lines(self, value)
	local ipmasks = {}
	value = clean_text(value)
	string.gsub(value, "[^\r\n]+", function(w) table.insert(ipmasks, api.trim(w)) end)
	for _, ipmask in ipairs(ipmasks) do
		if ipmask ~= "" and not ipmask:find("^#") and not ipmask:find("^geoip:") then
			if not (datatypes.ipmask4(ipmask) or datatypes.ipmask6(ipmask)) then
				return nil, ipmask .. " " .. translate("Not valid IP format, please re-enter!")
			end
		end
	end
	return value
end

local function validate_http_url(self, value)
	if type(value) == "table" then
		local out, seen = {}, {}
		for _, item in ipairs(value) do
			local u = api.trim(tostring(item or ""))
			if u ~= "" then
				if not u:match("^https?://[^%s/$.?#].[^%s]*$") then
					return nil, u .. " " .. translate("Must be a valid HTTP(S) URL.")
				end
				if not seen[u] then
					seen[u] = true
					out[#out + 1] = u
				end
			end
		end
		if #out == 0 then
			return nil, translate("At least one valid rule source URL is required.")
		end
		return out
	end
	local u = api.trim(tostring(value or ""))
	if u == "" or not u:match("^https?://[^%s/$.?#].[^%s]*$") then
		return nil, translate("Must be a valid HTTP(S) URL.")
	end
	return u
end

local function norm_url_list(v)
	local out = {}
	if type(v) == "table" then
		for _, item in ipairs(v) do
			local s = api.trim(tostring(item or ""))
			if s ~= "" then out[#out + 1] = s end
		end
	elseif type(v) == "string" then
		for item in v:gmatch("%S+") do
			local s = api.trim(item)
			if s ~= "" then out[#out + 1] = s end
		end
	end
	return out
end

local function same_list(a, b)
	if #a ~= #b then return false end
	for i = 1, #a do
		if a[i] ~= b[i] then return false end
	end
	return true
end

local function is_rule_sources_customized(map_obj)
	for _, k in ipairs({ "gfwlist_url", "chnroute_url", "chnroute6_url", "chnlist_url" }) do
		local cur = norm_url_list(map_obj:get("@global_rules[0]", k))
		if #cur > 0 and not same_list(cur, DEFAULT_RULE_SOURCES[k]) then
			return true
		end
	end
	local cur_gs = api.trim(tostring(map_obj:get("@global_rules[0]", "geosite_url") or ""))
	if cur_gs ~= "" and cur_gs ~= DEFAULT_RULE_SOURCES.geosite_url then
		return true
	end
	if has_xray then
		local cur_gi = api.trim(tostring(map_obj:get("@global_rules[0]", "geoip_url") or ""))
		if cur_gi ~= "" and cur_gi ~= DEFAULT_RULE_SOURCES.geoip_url then
			return true
		end
	end
	return false
end

local function add_rule_file_option(sec, tab, opt_name, file_name, title, desc, rows, validator, placeholder)
	local fpath = rule_dir .. file_name
	local o = sec:taboption(tab, TextValue, opt_name, title, desc)
	o.rows = rows or 7
	o.wrap = "off"
	if placeholder then
		o.placeholder = placeholder
	end
	local function touch_rule_delta(map_obj)
		map_obj.changed = true
		map_obj:set("@global[0]", "flush_set", "1")
		map_obj:set(sec.section, "last_mod", tostring(os.time()))
	end
	o.cfgvalue = function()
		return fs.readfile(fpath) or ""
	end
	o.write = function(self, section, value)
		local normalized = (value or ""):gsub("\r\n", "\n")
		if validator == validate_domain_lines then
			normalized = normalize_domain_text(normalized)
			if normalized ~= "" then normalized = normalized .. "\n" end
		end
		local prev = fs.readfile(fpath) or ""
		if normalized ~= prev then
			fs.writefile(fpath, normalized)
			touch_rule_delta(self.map)
		end
	end
	o.remove = function(self)
		local prev = fs.readfile(fpath) or ""
		if prev ~= "" then
			fs.writefile(fpath, "")
			touch_rule_delta(self.map)
		end
	end
	if validator then
		o.validate = validator
	end
	return o
end

s = m:section(NamedSection, "@global_rules[0]", "global_rules")

s:tab("custom_list", translate("Custom Rule Lists"))
s:tab("rule_update", translate("Rule Library & Update"))

-- [[ Tab 1: Custom Direct / Proxy / Block Lists ]] --
local cur_gnode_id = m:get("@global[0]", "node") or ""
local cur_gnode_sec = (cur_gnode_id ~= "") and m:get(cur_gnode_id) or nil
local is_simple_takeover_active = (cur_gnode_sec and cur_gnode_sec.protocol == "_shunt" and cur_gnode_sec.simple_takeover ~= "0")

if is_simple_takeover_active then
	local spl_url = api.url("simple_shunt")
	local o_notice = s:taboption("custom_list", DummyValue, "_custom_list_scope_tip", "")
	o_notice.template = m:template_path("/cbi/fullwidth_html")
	o_notice.rawhtml = true
	o_notice.cfgvalue = function()
		return string.format([[
			<div style="padding:9px 13px;border-radius:8px;border:1px solid rgba(59,130,246,0.35);background:rgba(59,130,246,0.08);font-size:12.5px;line-height:1.6;">
				<b>%s</b>：%s
				<a href="%s" style="margin-left:6px;font-weight:600;text-decoration:underline;white-space:nowrap;">%s →</a>
			</div>
		]],
		translate("Simple Shunt Takeover Active"),
		translate("Global traffic and domain/IP shunting are currently managed centrally by Simple Shunt. Lists on this tab apply when using a normal proxy node (or when Simple Shunt full takeover is turned off)."),
		spl_url,
		translate("Open Simple Shunt"))
	end
end

add_rule_file_option(
	s, "custom_list", "direct_host", "direct_host",
	translate("Direct Domains"),
	translate("One domain per line (supports # comments and geosite: tags). Matched traffic always connects directly."),
	6, validate_domain_lines, "example.cn\ngeosite:cn"
)

add_rule_file_option(
	s, "custom_list", "direct_ip", "direct_ip",
	translate("Direct IPs / CIDRs"),
	translate("One IPv4/IPv6 address or CIDR per line. Matched destination IPs bypass proxy."),
	5, validate_ip_lines, "223.5.5.5\n192.168.2.0/24"
)

add_rule_file_option(
	s, "custom_list", "proxy_host", "proxy_host",
	translate("Proxy Domains"),
	translate("One domain per line (supports # comments and geosite: tags). Matched traffic is routed via proxy."),
	6, validate_domain_lines, "google.com\ngeosite:openai"
)

add_rule_file_option(
	s, "custom_list", "proxy_ip", "proxy_ip",
	translate("Proxy IPs / CIDRs"),
	translate("One IPv4/IPv6 address or CIDR per line. Matched destination IPs are routed via proxy (explicit remote private subnets such as 10.8.0.0/16 automatically penetrate built-in RFC private direct exemptions)."),
	5, validate_ip_lines, "8.8.8.8\n91.108.4.0/20"
)

add_rule_file_option(
	s, "custom_list", "block_host", "block_host",
	translate("Block Domains"),
	translate("One domain per line. Matched requests are rejected immediately."),
	5, validate_domain_lines, "ads.example.com"
)

add_rule_file_option(
	s, "custom_list", "block_ip", "block_ip",
	translate("Block IPs / CIDRs"),
	translate("One IPv4/IPv6 address or CIDR per line. Matched destination IPs are dropped."),
	5, validate_ip_lines, ""
)

-- [[ Tab 2: Rule Library Status, Auto Update & Collapsible Custom Source URLs ]] --
local flags = { "gfwlist_update", "chnroute_update", "chnroute6_update", "chnlist_update", "geosite_update" }
if has_xray then
	table.insert(flags, 5, "geoip_update")
end
for _, f in ipairs(flags) do
	o = s:taboption("rule_update", Flag, f)
	o.rmempty = false
end

if is_simple_takeover_active then
	local spl_rs_url = api.url("simple_shunt") .. "?tab=params"
	local o_ru_tip = s:taboption("rule_update", DummyValue, "_rule_update_simple_tip", "")
	o_ru_tip.template = m:template_path("/cbi/fullwidth_html")
	o_ru_tip.rawhtml = true
	o_ru_tip.cfgvalue = function()
		return string.format([[
			<div style="padding:9px 13px;border-radius:8px;border:1px solid rgba(59,130,246,0.35);background:rgba(59,130,246,0.08);font-size:12.5px;line-height:1.6;">
				<b>%s</b>：%s
				<a href="%s" style="margin-left:6px;font-weight:600;text-decoration:underline;white-space:nowrap;">%s →</a>
			</div>
		]],
		translate("Simple Shunt Rule Sets"),
		translate("Sing-Box Simple Shunt automatically downloads and refreshes .srs rule sets according to Shunt Parameters; the GFW/China/Geosite files below serve normal node presets, hybrid shunting, and geosite: tag expansion."),
		spl_rs_url,
		translate("Shunt Parameters"))
	end
end

o = s:taboption("rule_update", DummyValue, "_rule_version_panel")
o.template = m:template_path("/rule/rule_version")

o = s:taboption("rule_update", ListValue, "update_week_mode", translate("Auto Update Mode"))
o:value("", translate("Disable"))
o:value("7", translate("Daily (Recommended)"))
o:value("1", translate("Weekly (Every Monday)"))
o:value("8", translate("Fixed Interval"))
o.default = "7"
o.forcewrite = true
o.cfgvalue = function(self, section)
	local v = self.map:get(section, self.option)
	if v == nil then return "" end
	v = tostring(v)
	if v == "0" or v == "2" or v == "3" or v == "4" or v == "5" or v == "6" then
		return "1"
	end
	return v
end

o = s:taboption("rule_update", Value, "update_time_mode", translate("Update Time"),
	translate("Recommended after 06:00 when upstream daily rule builds complete."))
o:value("06:30", "06:30 (" .. translate("Recommended") .. ")")
o:value("05:30", "05:30")
o:value("07:30", "07:30")
o:value("04:30", "04:30")
o:value("03:30", "03:30")
o:value("12:30", "12:30")
o:value("23:30", "23:30")
o.default = "06:30"
o.placeholder = "06:30"
o.datatype = "timehhmm"
o.forcewrite = true
o:depends("update_week_mode", "7")
o:depends("update_week_mode", "1")
o.cfgvalue = function(self, section)
	local v = api.trim(tostring(self.map:get(section, self.option) or ""))
	if v == "" or v == "0:00" or v == "00:00" then
		return "06:30"
	end
	return v
end

o = s:taboption("rule_update", ListValue, "update_interval_mode", translate("Update Interval"))
o:value("6", translate("Every 6 hours"))
o:value("12", translate("Every 12 hours"))
o.default = "12"
o.forcewrite = true
o:depends("update_week_mode", "8")
o.cfgvalue = function(self, section)
	local n = tonumber(self.map:get(section, self.option))
	if not n then return "12" end
	return (n <= 8) and "6" or "12"
end

-- Collapsible Advanced Rule Source URLs Drawer (no CBI :depends() so collapsed values are always preserved on Save & Apply)
local o_drawer = s:taboption("rule_update", DummyValue, "_rule_sources_drawer", "")
o_drawer.template = m:template_path("/cbi/fullwidth_html")
o_drawer.rawhtml = true
o_drawer.write = function() end
o_drawer.remove = function() end
o_drawer.cfgvalue = function()
	local is_custom = is_rule_sources_customized(m)
	local badge_html
	if is_custom then
		badge_html = string.format(
			[[<span class="pw-rs-pill pw-rs-pill-custom">%s</span>]],
			xml.pcdata(translate("Customized")))
	else
		badge_html = string.format(
			[[<span class="pw-rs-pill">%s</span>]],
			xml.pcdata(translate("Recommended Defaults")))
	end
	local srs_link_html = ""
	if has_singbox then
		srs_link_html = string.format(
			[[<a href="%s" class="pw-rs-srs-link" onclick="event.stopPropagation();">%s →</a>]],
			api.url("simple_shunt") .. "?tab=params",
			xml.pcdata(translate("Sing-Box .srs Rule-Set Mirror")))
	end
	local reset_disp = is_custom and "inline-flex" or "none"
	return string.format([[
		<style>
			body:not(.pw-rule-sources-open) div.cbi-value[id$="-gfwlist_url"],
			body:not(.pw-rule-sources-open) div.cbi-value[id$="-chnroute_url"],
			body:not(.pw-rule-sources-open) div.cbi-value[id$="-chnroute6_url"],
			body:not(.pw-rule-sources-open) div.cbi-value[id$="-chnlist_url"],
			body:not(.pw-rule-sources-open) div.cbi-value[id$="-geosite_url"],
			body:not(.pw-rule-sources-open) div.cbi-value[id$="-geoip_url"] {
				display: none !important;
			}
			.pw-rs-drawer {
				margin: 14px 0 6px 0;
				padding: 11px 14px;
				border-radius: 9px;
				border: 1px solid rgba(128, 128, 128, 0.22);
				background: rgba(128, 128, 128, 0.045);
				display: flex;
				flex-wrap: wrap;
				align-items: center;
				justify-content: space-between;
				gap: 10px 14px;
				cursor: pointer;
				user-select: none;
				transition: border-color 0.15s ease, background 0.15s ease;
			}
			.pw-rs-drawer:hover {
				border-color: rgba(59, 130, 246, 0.42);
			}
			html[data-darkmode="true"] .pw-rs-drawer {
				border-color: rgba(255, 255, 255, 0.14);
				background: rgba(255, 255, 255, 0.04);
			}
			html[data-darkmode="true"] .pw-rs-drawer:hover {
				border-color: rgba(96, 165, 250, 0.48);
			}
			.pw-rs-head {
				display: flex;
				flex-direction: column;
				gap: 3px;
				flex: 1 1 320px;
				min-width: 0;
			}
			.pw-rs-title-row {
				display: flex;
				flex-wrap: wrap;
				align-items: center;
				gap: 7px;
				font-size: 13.5px;
				font-weight: 600;
			}
			.pw-rs-chevron {
				display: inline-block;
				width: 14px;
				font-size: 12px;
				opacity: 0.78;
				transition: transform 0.15s ease;
			}
			body.pw-rule-sources-open .pw-rs-chevron {
				transform: rotate(90deg);
			}
			.pw-rs-pill {
				display: inline-flex;
				align-items: center;
				padding: 1px 8px;
				border-radius: 999px;
				font-size: 11.5px;
				font-weight: 600;
				border: 1px solid rgba(128, 128, 128, 0.25);
				background: rgba(128, 128, 128, 0.08);
				opacity: 0.88;
			}
			.pw-rs-pill-custom {
				border-color: rgba(37, 99, 235, 0.35);
				background: rgba(37, 99, 235, 0.10);
				color: #2563eb;
				opacity: 1;
			}
			html[data-darkmode="true"] .pw-rs-pill-custom {
				border-color: rgba(96, 165, 250, 0.4);
				background: rgba(59, 130, 246, 0.18);
				color: #93c5fd;
			}
			.pw-rs-sub {
				font-size: 12px;
				opacity: 0.74;
				line-height: 1.5;
				padding-left: 21px;
			}
			.pw-rs-actions {
				display: flex;
				flex-wrap: wrap;
				align-items: center;
				gap: 8px;
			}
			.pw-rs-srs-link {
				font-size: 12px;
				font-weight: 600;
				text-decoration: underline;
				white-space: nowrap;
				opacity: 0.88;
			}
		</style>
		<input type="hidden" id="pw_reset_rule_sources" name="pw_reset_rule_sources" value="0" />
		<div class="pw-rs-drawer" onclick="window.pwToggleRuleSources && window.pwToggleRuleSources(event);">
			<div class="pw-rs-head">
				<div class="pw-rs-title-row">
					<span class="pw-rs-chevron">▸</span>
					<span>%s</span>
					%s
				</div>
				<div class="pw-rs-sub">%s</div>
			</div>
			<div class="pw-rs-actions" onclick="event.stopPropagation();">
				%s
				<button type="button" class="btn cbi-button cbi-button-reset" id="pw_rs_reset_btn" data-is-custom="%s" style="display:%s;" onclick="return window.pwResetRuleSources(event);">%s</button>
				<button type="button" class="btn cbi-button cbi-button-edit" id="pw_rs_toggle_btn" onclick="return window.pwToggleRuleSources(event);">%s</button>
			</div>
		</div>
		<script type="text/javascript">
			(function() {
				var TXT_SHOW = %s;
				var TXT_HIDE = %s;
				var TXT_CONFIRM_RESET = %s;
				window.pwSetRuleSourcesOpen = function(open) {
					if (open) {
						document.body.classList.add("pw-rule-sources-open");
					} else {
						document.body.classList.remove("pw-rule-sources-open");
					}
					var tBtn = document.getElementById("pw_rs_toggle_btn");
					if (tBtn) tBtn.textContent = open ? TXT_HIDE : TXT_SHOW;
					var rBtn = document.getElementById("pw_rs_reset_btn");
					if (rBtn) {
						var isCustom = rBtn.getAttribute("data-is-custom") === "1";
						rBtn.style.display = (open || isCustom) ? "inline-flex" : "none";
					}
				};
				window.pwToggleRuleSources = function(ev) {
					if (ev && ev.stopPropagation) ev.stopPropagation();
					var nextOpen = !document.body.classList.contains("pw-rule-sources-open");
					window.pwSetRuleSourcesOpen(nextOpen);
					return false;
				};
				window.pwResetRuleSources = function(ev) {
					if (ev && ev.stopPropagation) ev.stopPropagation();
					if (!window.confirm(TXT_CONFIRM_RESET)) return false;
					var hid = document.getElementById("pw_reset_rule_sources");
					if (hid) hid.value = "1";
					var pageBtn = document.querySelector('.cbi-page-actions .cbi-button-apply, .cbi-page-actions input[name="cbi.apply"], .cbi-page-actions button[name="cbi.apply"], .cbi-page-actions .cbi-button-save, .cbi-page-actions input[name="cbi.save"]');
					if (pageBtn) {
						pageBtn.click();
					} else if (hid && hid.form) {
						hid.form.submit();
					}
					return false;
				};
				document.addEventListener("DOMContentLoaded", function() {
					var suffixes = ["-gfwlist_url", "-chnroute_url", "-chnroute6_url", "-chnlist_url", "-geosite_url", "-geoip_url"];
					var hasErr = suffixes.some(function(sfx) {
						var row = document.querySelector('div.cbi-value[id$="' + sfx + '"]');
						return row && (row.classList.contains("cbi-value-error") || row.querySelector(".cbi-input-invalid, .cbi-value-error"));
					});
					if (hasErr || window.location.search.indexOf("open_sources=1") !== -1) {
						window.pwSetRuleSourcesOpen(true);
					}
				});
			})();
		</script>
	]],
	xml.pcdata(translate("Advanced: Custom Rule Source URLs")),
	badge_html,
	xml.pcdata(translate("Preconfigured with actively maintained upstream feeds. Multi-source lists merge and deduplicate automatically, skipping any unreachable sub-source without aborting.")),
	srs_link_html,
	is_custom and "1" or "0",
	reset_disp,
	xml.pcdata(translate("Restore Default Sources")),
	xml.pcdata(translate("Customize Rule Update URLs")),
	api.jsonc.stringify(translate("Customize Rule Update URLs")) or '"Customize"',
	api.jsonc.stringify(translate("Hide Rule Update URLs")) or '"Hide"',
	api.jsonc.stringify(translate("Restore all rule source URLs to the built-in recommended defaults?")) or '"Confirm?"')
end

local rec_tag = " (" .. translate("Recommended") .. ")"
local main_prefix = "[" .. translate("Main List") .. "] "
local addon_prefix = "[" .. translate("Add-on") .. "] "

o = s:taboption("rule_update", DynamicList, "gfwlist_url", translate("GFW domains(gfwlist) Update URL"))
o:value("https://github.com/Loyalsoldier/v2ray-rules-dat/releases/latest/download/gfw.txt", "Loyalsoldier/v2ray-rules-dat" .. rec_tag)
o:value("https://raw.githubusercontent.com/Loukky/gfwlist-by-loukky/HEAD/gfwlist.txt", "Loukky/gfwlist-by-loukky")
o:value("https://raw.githubusercontent.com/gfwlist/gfwlist/HEAD/gfwlist.txt", "gfwlist/gfwlist")
o.default = DEFAULT_RULE_SOURCES.gfwlist_url[1]
o.validate = validate_http_url

o = s:taboption("rule_update", DynamicList, "chnroute_url", translate("China IPs(chnroute) Update URL"))
o:value("https://ispip.clang.cn/all_cn.txt", "Clang.CN" .. rec_tag)
o:value("https://raw.githubusercontent.com/gaoyifan/china-operator-ip/ip-lists/china.txt", "gaoyifan/china-operator-ip")
o:value("https://raw.githubusercontent.com/soffchen/GeoIP2-CN/release/CN-ip-cidr.txt", "soffchen/GeoIP2-CN (chnroutes2)")
o.default = DEFAULT_RULE_SOURCES.chnroute_url[1]
o.validate = validate_http_url

o = s:taboption("rule_update", DynamicList, "chnroute6_url", translate("China IPv6s(chnroute6) Update URL"))
o:value("https://ispip.clang.cn/all_cn_ipv6.txt", "Clang.CN IPv6" .. rec_tag)
o:value("https://raw.githubusercontent.com/gaoyifan/china-operator-ip/ip-lists/china6.txt", "gaoyifan/china-operator-ip IPv6")
o.default = DEFAULT_RULE_SOURCES.chnroute6_url[1]
o.validate = validate_http_url

o = s:taboption("rule_update", DynamicList, "chnlist_url", translate("China List(Chnlist) Update URL"),
	translate("Multiple sources merge and deduplicate automatically. Keep at least one [Main List] when adding [Add-on] items."))
o:value("https://github.com/Loyalsoldier/v2ray-rules-dat/releases/latest/download/china-list.txt", main_prefix .. "Loyalsoldier/china-list" .. rec_tag)
o:value("https://raw.githubusercontent.com/felixonmars/dnsmasq-china-list/HEAD/accelerated-domains.china.conf", main_prefix .. "felixonmars/dnsmasq-china-list")
o:value("https://github.com/Loyalsoldier/v2ray-rules-dat/releases/latest/download/apple-cn.txt", addon_prefix .. "Loyalsoldier/apple-cn")
o:value("https://github.com/Loyalsoldier/v2ray-rules-dat/releases/latest/download/google-cn.txt", addon_prefix .. "Loyalsoldier/google-cn")
o:value("https://raw.githubusercontent.com/felixonmars/dnsmasq-china-list/HEAD/apple.china.conf", addon_prefix .. "felixonmars/apple.china")
o.default = DEFAULT_RULE_SOURCES.chnlist_url[1]
o.validate = validate_http_url

if has_xray then
	o = s:taboption("rule_update", Value, "geoip_url", translate("GeoIP Update URL"))
	o:value("https://github.com/Loyalsoldier/geoip/releases/latest/download/geoip.dat", "Loyalsoldier/geoip" .. rec_tag)
	o:value("https://github.com/MetaCubeX/meta-rules-dat/releases/latest/download/geoip.dat", "MetaCubeX/geoip")
	o.default = DEFAULT_RULE_SOURCES.geoip_url
	o.rmempty = false
	o.validate = validate_http_url
end

local geosite_desc = has_xray
	and translate("Used by Xray routing and ChinaDNS-NG geosite: tag expansion.")
	or translate("Used to expand geosite: tags in Custom Rule Lists and Simple Shunt Hybrid Mode.")
o = s:taboption("rule_update", Value, "geosite_url", translate("Geosite Update URL"), geosite_desc)
o:value("https://github.com/Loyalsoldier/v2ray-rules-dat/releases/latest/download/geosite.dat", "Loyalsoldier/geosite" .. rec_tag)
o:value("https://github.com/MetaCubeX/meta-rules-dat/releases/latest/download/geosite.dat", "MetaCubeX/geosite")
o.default = DEFAULT_RULE_SOURCES.geosite_url
o.rmempty = false
o.validate = validate_http_url

m.on_before_save = function(self)
	if http.formvalue("pw_reset_rule_sources") == "1" then
		local r_sid = "@global_rules[0]"
		self.uci:foreach(self.config, "global_rules", function(sec)
			if sec and sec[".name"] then
				r_sid = sec[".name"]
				return false
			end
		end)
		for _, k in ipairs({ "gfwlist_url", "chnroute_url", "chnroute6_url", "chnlist_url" }) do
			if self.uci.set_list then
				self.uci:set_list(self.config, r_sid, k, DEFAULT_RULE_SOURCES[k])
			else
				self:set(r_sid, k, DEFAULT_RULE_SOURCES[k])
			end
		end
		self:set(r_sid, "geosite_url", DEFAULT_RULE_SOURCES.geosite_url)
		if has_xray then
			self:set(r_sid, "geoip_url", DEFAULT_RULE_SOURCES.geoip_url)
		end
		self.changed = true
	end
	self:set("@global[0]", "flush_set", "1")
end

return api.return_map(m)
