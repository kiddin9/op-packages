local api = require "luci.kwall.api"
local http = require "luci.http"
local xml = require "luci.xml"
local simple_util = require "luci.kwall.util_simple_shunt"
if simple_util and simple_util.ensure_user_rule_files_migrated then simple_util.ensure_user_rule_files_migrated(false) end
local fs = api.fs
local datatypes = api.datatypes
local has_singbox = api.finded_com("sing-box")
local rule_dir = string.format("/etc/%s/rules/", api.appname)
local stock_rule_dir = "/usr/share/kwall/rules/"

local CUSTOM_LIST_FILES = {
	"direct_host", "direct_ip",
	"proxy_host", "proxy_ip",
	"block_host", "block_ip",
}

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
m:appendTemplate("/cbi/workspace_tabs", { ws_domain = "shunt", ws_active = "rule" })

local function clean_text(text)
	if not text then return "" end
	local nbsp = string.char(0xC2, 0xA0)
	local fullwidth_space = string.char(0xE3, 0x80, 0x80)
	return tostring(text)
		:gsub("\t", " ")
		:gsub(nbsp, " ")
		:gsub(fullwidth_space, " ")
		:gsub("^%s+", "")
		:gsub("%s+$", "\n")
		:gsub("\r\n", "\n")
		:gsub("[ \t]*\n[ \t]*", "\n")
end

local function split_rule_and_comment(raw)
	local line = api.trim(raw or "")
	if line == "" then return "", nil end
	if line:sub(1, 1) == "#" then
		return "", line
	end
	if line:find("^regexp:") then
		local r_body, r_cmt = line:match("^(regexp:%S+)%s+(#.*)$")
		if r_body then
			return api.trim(r_body), api.trim(r_cmt)
		end
		return line, nil
	end
	-- When a user pastes a full URL like https://example.com/path#fragment (no whitespace before #),
	-- strip the URL fragment rather than treating #fragment as a trailing rule comment.
	if line:find("^%a[%w%+%-%.]*://") then
		local u_token, u_cmt = line:match("^(%S+)%s+(#.*)$")
		if u_token then
			return api.trim(u_token:gsub("#.*$", "")), api.trim(u_cmt)
		end
		return api.trim(line:gsub("#.*$", "")), nil
	end
	local body, cmt = line:match("^([^#]-)%s*(#.*)$")
	if body then
		return api.trim(body), api.trim(cmt)
	end
	return line, nil
end

local function normalize_domain_text(value)
	local out, bodies, seen = {}, {}, {}
	value = clean_text(value)
	for raw in value:gmatch("[^\r\n]+") do
		local body, cmt = split_rule_and_comment(raw)
		if body == "" then
			if cmt and cmt ~= "" then
				out[#out + 1] = cmt
			end
		else
			local clean_body = api.sanitize_domain_entry(body)
			if clean_body ~= "" then
				local dedup_key = clean_body:find("^regexp:") and clean_body or clean_body:lower()
				if dedup_key:find("^domain:") then
					dedup_key = api.trim(dedup_key:sub(8)):gsub("^%.+", "")
				end
				if not seen[dedup_key] then
					seen[dedup_key] = true
					bodies[#bodies + 1] = clean_body
					out[#out + 1] = (cmt and cmt ~= "") and (clean_body .. " " .. cmt) or clean_body
				end
			end
		end
	end
	return table.concat(out, "\n"), bodies
end

local function validate_domain_lines(self, value)
	if http.formvalue("pw_reset_custom_lists") == "1" then
		return value or ""
	end
	local norm, hosts = normalize_domain_text(value)
	for _, host in ipairs(hosts) do
		if host ~= "" then
			if host:find("^geosite:") then
				local tag = api.trim(host:sub(9))
				if tag == "" or not tag:match("^[%w!@%.%_%-]+$") then
					return nil, host .. " " .. translate("Not valid domain name, please re-enter!")
				end
			elseif host:find("^regexp:") then
				if api.trim(host:sub(8)) == "" then
					return nil, host .. " " .. translate("Not valid domain name, please re-enter!")
				end
			elseif host:find("^keyword:") then
				if api.trim(host:sub(9)) == "" or host:sub(9):find("%s") then
					return nil, host .. " " .. translate("Not valid domain name, please re-enter!")
				end
			else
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
	end
	return norm
end

local function is_valid_ip_or_cidr(s)
	if not s or s == "" then return false, nil end
	local ip, mask = s:match("^([^/]+)/(%d+)$")
	if ip and mask then
		local m = tonumber(mask)
		if datatypes.ip4addr(ip) and m and m >= 0 and m <= 32 then
			local key = (m == 32) and ip:lower() or (ip:lower() .. "/" .. tostring(m))
			return true, key
		elseif datatypes.ip6addr(ip) and m and m >= 0 and m <= 128 then
			local key = (m == 128) and ip:lower() or (ip:lower() .. "/" .. tostring(m))
			return true, key
		end
		return false, nil
	elseif datatypes.ip4addr(s) or datatypes.ip6addr(s) then
		return true, s:lower()
	end
	return false, nil
end

local function normalize_ip_text(value)
	local out, bodies, seen = {}, {}, {}
	value = clean_text(value)
	for raw in value:gmatch("[^\r\n]+") do
		local body, cmt = split_rule_and_comment(raw)
		if body == "" then
			if cmt and cmt ~= "" then
				out[#out + 1] = cmt
			end
		else
			local ok, key = is_valid_ip_or_cidr(body)
			local dedup_key = ok and key or body:lower()
			if not seen[dedup_key] then
				seen[dedup_key] = true
				bodies[#bodies + 1] = body
				out[#out + 1] = (cmt and cmt ~= "") and (body .. " " .. cmt) or body
			end
		end
	end
	return table.concat(out, "\n"), bodies
end

local function validate_ip_lines(self, value)
	if http.formvalue("pw_reset_custom_lists") == "1" then
		return value or ""
	end
	local norm, ipmasks = normalize_ip_text(value)
	for _, ipmask in ipairs(ipmasks) do
		if ipmask ~= "" then
			if ipmask:lower():find("^geoip[/:]") then
				return nil, ipmask .. " — " .. translate("GeoIP tags are not supported in IP/CIDR lists; use Shunt Rules for GeoIP rule sets.")
			end
			if not is_valid_ip_or_cidr(ipmask) then
				return nil, ipmask .. " " .. translate("Not valid IP format, please re-enter!")
			end
		end
	end
	return norm
end

local function validate_http_url(self, value)
	if http.formvalue("pw_reset_rule_sources") == "1" then
		return value
	end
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

	return false
end

local function touch_rule_delta(map_obj, sec_id)
	map_obj.changed = true
	if sec_id then
		map_obj:set(sec_id, "last_mod", tostring(os.time()))
	end
end

local function add_rule_file_option(sec, tab, opt_name, file_name, title, desc, rows, validator, placeholder, init_cnt)
	local fpath = rule_dir .. file_name
	local badge_title = string.format(
		[[%s <span class="pw-cl-cnt" data-cl-cnt="%s">%d</span>]],
		xml.pcdata(title),
		xml.pcdata(opt_name),
		tonumber(init_cnt) or 0
	)
	local o = sec:taboption(tab, TextValue, opt_name, badge_title, desc)
	o.rows = rows or 6
	o.wrap = "off"
	if placeholder and placeholder ~= "" then
		o.placeholder = placeholder
	end
	o.cfgvalue = function()
		return fs.readfile(fpath) or ""
	end
	o.write = function(self, section, value)
		if http.formvalue("pw_reset_custom_lists") == "1" then
			return
		end
		local normalized = (value or ""):gsub("\r\n", "\n")
		if validator == validate_domain_lines then
			normalized = normalize_domain_text(normalized)
		elseif validator == validate_ip_lines then
			normalized = normalize_ip_text(normalized)
		end
		if normalized ~= "" and normalized:sub(-1) ~= "\n" then
			normalized = normalized .. "\n"
		end
		local prev = fs.readfile(fpath) or ""
		if normalized ~= prev then
			fs.mkdirr(rule_dir)
			fs.writefile(fpath, normalized)
			touch_rule_delta(self.map, sec.section)
		end
	end
	o.remove = function(self)
		if http.formvalue("pw_reset_custom_lists") == "1" then
			return
		end
		local prev = fs.readfile(fpath) or ""
		if prev ~= "" then
			fs.mkdirr(rule_dir)
			fs.writefile(fpath, "")
			touch_rule_delta(self.map, sec.section)
		end
	end
	if validator then
		o.validate = validator
	end
	return o
end

s = m:section(NamedSection, "@global_rules[0]", "global_rules")

s:tab("custom_list", translate("Custom Rule Lists"))
s:tab("srs_view", translate("Rule-Set Inspector"))
s:tab("rule_update", translate("Rule Library & Update"))
local _req_tab = http.formvalue("tab")
s.selected_tab = (_req_tab == "rule_update" and "rule_update") or (_req_tab == "srs_view" and "srs_view") or "custom_list"

-- [[ Tab 1: Custom Direct / Proxy / Block Lists ]] --
local cur_gnode_id = m:get("@global[0]", "node") or ""
local cur_gnode_sec = (cur_gnode_id ~= "") and m:get(cur_gnode_id) or nil
local is_simple_takeover_active = (cur_gnode_sec and cur_gnode_sec.protocol == "_shunt" and cur_gnode_sec.simple_takeover ~= "0")
local cl_ui_meta = (simple_util and simple_util.inspect_custom_rule_lists_ui) and simple_util.inspect_custom_rule_lists_ui() or {
	counts = {},
	is_customized = false,
	dup_conflicts = {},
}
local cl_counts = cl_ui_meta.counts or {}

local o_cl_hdr = s:taboption("custom_list", DummyValue, "_custom_list_header", "")
o_cl_hdr.template = m:template_path("/cbi/fullwidth_html")
o_cl_hdr.rawhtml = true
o_cl_hdr.write = function() end
o_cl_hdr.remove = function() end
o_cl_hdr.cfgvalue = function()
	local latest_meta = (simple_util and simple_util.inspect_custom_rule_lists_ui) and simple_util.inspect_custom_rule_lists_ui() or cl_ui_meta
	local cnts = latest_meta.counts or {}
	local bcnts = latest_meta.builtin_counts or {}
	local btotal = tonumber(latest_meta.builtin_total) or 0
	local bactive = (latest_meta.builtin_active ~= false)
	local is_cust = latest_meta.is_customized and true or false
	local dups = latest_meta.dup_conflicts or {}

	local d_sum = (cnts.direct_host or 0) + (cnts.direct_ip or 0)
	local p_sum = (cnts.proxy_host or 0) + (cnts.proxy_ip or 0)
	local b_sum = (cnts.block_host or 0) + (cnts.block_ip or 0)

	local builtin_pill
	if bactive then
		builtin_pill = string.format(
			[[<span class="pw-rs-pill" style="border-color:rgba(22,163,74,0.34);background:rgba(22,163,74,0.10);color:#15803d;opacity:1;">✓ %s (%d)</span>]],
			xml.pcdata(translate("Built-in Baseline Active")),
			btotal
		)
	else
		builtin_pill = string.format(
			[[<span class="pw-rs-pill">%s</span>]],
			xml.pcdata(translate("Return-Home Mode: Built-in baseline bypassed"))
		)
	end
	if is_cust then
		builtin_pill = builtin_pill .. " " .. string.format(
			[[<span class="pw-rs-pill pw-rs-pill-custom">%s</span>]],
			xml.pcdata(translate("Custom Rules Added"))
		)
	end

	local reset_btn = is_cust
		and string.format(
			[[<button type="button" class="btn cbi-button cbi-button-reset" style="margin:0 !important;" onclick="return window.pwResetCustomLists(event);">%s</button>]],
			xml.pcdata(translate("Clear Custom Lists")))
		or ""

	local file_labels = {
		block_host = translate("Block Domains"),
		block_ip = translate("Block IPs / CIDRs"),
		direct_host = translate("Direct Domains"),
		direct_ip = translate("Direct IPs / CIDRs"),
		proxy_host = translate("Proxy Domains"),
		proxy_ip = translate("Proxy IPs / CIDRs"),
	}
	local dup_alert_html = ""
	if #dups > 0 then
		local items_html = {}
		local max_show = math.min(#dups, 5)
		for i = 1, max_show do
			local c = dups[i]
			items_html[#items_html + 1] = string.format(
				"<code>%s</code> (%s &gt; %s)",
				xml.pcdata(c.item),
				xml.pcdata(file_labels[c.winner] or c.winner),
				xml.pcdata(file_labels[c.shadowed] or c.shadowed)
			)
		end
		local more = (#dups > max_show) and string.format(" +%d", #dups - max_show) or ""
		dup_alert_html = string.format([[
			<div class="alert-message warning pw-inline-alert" style="margin:10px 0 2px 0;">
				<div class="pw-alert-body"><b>%s</b> %s%s</div>
			</div>
		]],
		xml.pcdata(translate("Duplicate entries across lists (higher-priority list wins):")),
		table.concat(items_html, " · "),
		xml.pcdata(more))
	end

	local function count_pin_lines(sec_id)
		local sec = m:get(sec_id)
		if not sec then return 0, {} end
		local cnt = 0
		local samples = {}
		for _, fld in ipairs({ "domain_list", "ip_list" }) do
			local raw = sec[fld] or ""
			local lines = type(raw) == "table" and raw or { tostring(raw) }
			for _, chunk in ipairs(lines) do
				for ln in tostring(chunk):gmatch("[^\r\n]+") do
					ln = api.trim(ln)
					if ln ~= "" and ln:sub(1, 1) ~= "#" then
						cnt = cnt + 1
						if #samples < 3 then
							samples[#samples + 1] = ln:gsub("^domain:", ""):gsub("^full:", "")
						end
					end
				end
			end
		end
		return cnt, samples
	end
	local pin_d_cnt, pin_d_smp = count_pin_lines("spl_pin_direct")
	local pin_p_cnt, pin_p_smp = count_pin_lines("spl_pin_proxy")
	local pin_b_cnt, pin_b_smp = count_pin_lines("spl_pin_block")
	local pin_total = pin_d_cnt + pin_p_cnt + pin_b_cnt
	if pin_total > 0 or is_simple_takeover_active then
		local pin_badges = {}
		if pin_b_cnt > 0 then
			pin_badges[#pin_badges + 1] = string.format('<span class="pw-pill pw-pill-red">%s: %d</span>', xml.pcdata(translate("Pinned Block")), pin_b_cnt)
		end
		if pin_d_cnt > 0 then
			pin_badges[#pin_badges + 1] = string.format('<span class="pw-pill pw-pill-green">%s: %d</span>', xml.pcdata(translate("Pinned Direct")), pin_d_cnt)
		end
		if pin_p_cnt > 0 then
			pin_badges[#pin_badges + 1] = string.format('<span class="pw-pill pw-pill-blue">%s: %d</span>', xml.pcdata(translate("Pinned Proxy")), pin_p_cnt)
		end
		local smp_all = {}
		for _, lst in ipairs({ pin_b_smp, pin_d_smp, pin_p_smp }) do
			for _, it in ipairs(lst) do
				if #smp_all < 4 then smp_all[#smp_all + 1] = "<code>" .. xml.pcdata(it) .. "</code>" end
			end
		end
		local pin_body
		if pin_total > 0 then
			pin_body = string.format(
				"<b>%s</b>：%s %s%s",
				xml.pcdata(translate("Simple Shunt Quick-Pinned Rules Linked")),
				xml.pcdata(translate("Both Custom Rule Lists below (batch pre-match) and Quick-Pinned rules from Diagnostics / Live Connections take high-priority effect.")),
				table.concat(pin_badges, " "),
				(#smp_all > 0 and (" · " .. table.concat(smp_all, " ")) or "")
			)
		else
			pin_body = string.format(
				"<b>%s</b>：%s",
				xml.pcdata(translate("Simple Shunt Dual-Entry Sync")),
				xml.pcdata(translate("Custom Rule Lists below serve as high-priority batch pre-match lists; one-click pins from Live Connections & Diagnostics are managed in Simple Shunt Rules."))
			)
		end
		dup_alert_html = dup_alert_html .. string.format([[
			<div class="alert-message notice pw-inline-alert" style="margin:10px 0 2px 0;">
				<div class="pw-alert-body">%s</div>
				<div class="pw-alert-actions"><a class="btn cbi-button cbi-button-action" href="%s" style="text-decoration:none;margin:0 !important;">%s →</a></div>
			</div>
		]],
		pin_body,
		api.url("simple_shunt") .. "?tab=rules",
		xml.pcdata(translate("Manage Pinned Shunt Rules")))
	end

	local brules = (simple_util and simple_util.BUILTIN_CUSTOM_RULES) or {}
	local builtin_cards_html = {}
	local card_defs = {
		{ key = "direct_host", title = translate("Built-in Direct Domains"), accent = "#16a34a" },
		{ key = "direct_ip",   title = translate("Built-in Direct IPs"),     accent = "#16a34a" },
		{ key = "proxy_host",  title = translate("Built-in Proxy Domains"),  accent = "#2563eb" },
		{ key = "proxy_ip",    title = translate("Built-in Proxy IPs"),      accent = "#2563eb" },
	}
	for _, cd in ipairs(card_defs) do
		local grp_blocks = {}
		for _, grp in ipairs(brules[cd.key] or {}) do
			local tags = {}
			for _, it in ipairs(grp.items or {}) do
				tags[#tags + 1] = string.format(
					[[<code class="pw-bi-tok" data-bi-cat="%s" data-bi-val="%s" data-bi-tok="%s" onclick="return window.pwToggleBuiltinOverride && window.pwToggleBuiltinOverride(this);">%s</code>]],
					xml.pcdata(cd.key),
					xml.pcdata(it),
					xml.pcdata(tostring(it):lower()),
					xml.pcdata(it)
				)
			end
			grp_blocks[#grp_blocks + 1] = string.format(
				[[<div class="pw-bi-grp"><div class="pw-bi-grp-title">%s</div><div class="pw-bi-tags">%s</div></div>]],
				xml.pcdata(translate(grp.group)),
				table.concat(tags, "")
			)
		end
		builtin_cards_html[#builtin_cards_html + 1] = string.format(
			[[<div class="pw-bi-card" style="border-left:3px solid %s;"><div class="pw-bi-card-hd"><span>%s</span><span class="pw-cl-cnt">%d</span></div>%s</div>]],
			cd.accent,
			xml.pcdata(cd.title),
			tonumber(bcnts[cd.key]) or 0,
			table.concat(grp_blocks, "")
		)
	end
	local builtin_panel_html = string.format(
		[[<div id="pw_builtin_rules_drawer" class="pw-bi-drawer" style="display:none;"><div class="pw-bi-note">%s</div><div class="pw-bi-grid">%s</div></div>]],
		xml.pcdata(translate("These essential baseline entries are compiled directly into KWall and updated automatically with package upgrades. Click any entry below to one-click toggle an opposite custom override in the boxes below (overridden entries appear struck-through).")),
		table.concat(builtin_cards_html, "")
	)

	return string.format([[
		<style>
			.pw-cl-toolbar {
				padding: 10px 14px;
				border-radius: 9px;
				border: 1px solid var(--pw-sub-border, rgba(127, 127, 127, 0.22));
				background: var(--pw-sub-surface, rgba(127, 127, 127, 0.045));
				display: flex;
				flex-wrap: wrap;
				align-items: center;
				justify-content: space-between;
				gap: 8px 14px;
				margin-bottom: 4px;
			}
			.pw-cl-meta {
				display: flex;
				flex-direction: column;
				gap: 4px;
				flex: 1 1 360px;
				min-width: 0;
			}
			.pw-cl-chips {
				display: flex;
				flex-wrap: wrap;
				align-items: center;
				gap: 6px;
				font-size: 12.5px;
			}
			.pw-cl-chip {
				display: inline-flex;
				align-items: center;
				gap: 4px;
				padding: 1px 8px;
				border-radius: 999px;
				font-size: 11.5px;
				font-weight: 600;
				border: 1px solid rgba(127, 127, 127, 0.24);
				background: rgba(127, 127, 127, 0.07);
			}
			.pw-cl-chip-dir { border-color: rgba(22, 163, 74, 0.34); background: rgba(22, 163, 74, 0.10); color: #15803d; }
			.pw-cl-chip-prx { border-color: rgba(37, 99, 235, 0.34); background: rgba(37, 99, 235, 0.10); color: #1d4ed8; }
			.pw-cl-chip-blk { border-color: rgba(220, 38, 38, 0.34); background: rgba(220, 38, 38, 0.10); color: #b91c1c; }
			html[data-darkmode="true"] .pw-cl-chip-dir, html[data-pw-dark="1"] .pw-cl-chip-dir { color: #86efac; background: rgba(22, 163, 74, 0.18); }
			html[data-darkmode="true"] .pw-cl-chip-prx, html[data-pw-dark="1"] .pw-cl-chip-prx { color: #93c5fd; background: rgba(59, 130, 246, 0.18); }
			html[data-darkmode="true"] .pw-cl-chip-blk, html[data-pw-dark="1"] .pw-cl-chip-blk { color: #fca5a5; background: rgba(239, 68, 68, 0.18); }
			.pw-cl-sub {
				font-size: 12px;
				opacity: 0.78;
				line-height: 1.5;
			}
			.pw-cl-cnt {
				display: inline-flex;
				align-items: center;
				justify-content: center;
				min-width: 20px;
				height: 18px;
				padding: 0 6px;
				margin-left: 5px;
				border-radius: 999px;
				font-size: 11px;
				font-weight: 600;
				border: 1px solid rgba(127, 127, 127, 0.25);
				background: rgba(127, 127, 127, 0.09);
				vertical-align: middle;
			}
			.pw-cl-hit {
				display: none;
				align-items: center;
				justify-content: center;
				height: 18px;
				padding: 0 7px;
				margin-left: 6px;
				border-radius: 999px;
				font-size: 11px;
				font-weight: 600;
				color: var(--pw-probed-accent, #2563eb);
				background: color-mix(in srgb, var(--pw-probed-accent, #2563eb) 14%%, transparent);
				border: 1px solid color-mix(in srgb, var(--pw-probed-accent, #2563eb) 36%%, transparent);
				vertical-align: middle;
				cursor: pointer;
			}
			.pw-bi-drawer {
				margin: 8px 0 6px 0;
				padding: 12px 14px;
				border-radius: 9px;
				border: 1px dashed var(--pw-sub-border, rgba(127, 127, 127, 0.30));
				background: var(--pw-sub-surface, rgba(127, 127, 127, 0.035));
			}
			.pw-bi-note {
				font-size: 12px;
				opacity: 0.80;
				margin-bottom: 10px;
				line-height: 1.5;
			}
			.pw-bi-grid {
				display: grid;
				grid-template-columns: repeat(auto-fit, minmax(260px, 1fr));
				gap: 10px;
			}
			.pw-bi-card {
				padding: 9px 11px;
				border-radius: 8px;
				border: 1px solid var(--pw-sub-border, rgba(127, 127, 127, 0.20));
				background: rgba(127, 127, 127, 0.03);
			}
			.pw-bi-card-hd {
				display: flex;
				align-items: center;
				justify-content: space-between;
				font-size: 12.5px;
				font-weight: 600;
				margin-bottom: 6px;
			}
			.pw-bi-grp { margin-top: 6px; }
			.pw-bi-grp-title { font-size: 11px; opacity: 0.72; margin-bottom: 3px; }
			.pw-bi-tags { display: flex; flex-wrap: wrap; gap: 4px; }
			.pw-bi-tok {
				padding: 1px 6px;
				border-radius: 4px;
				font-size: 11px;
				font-family: ui-monospace, SFMono-Regular, Menlo, Monaco, Consolas, monospace;
				border: 1px solid rgba(127, 127, 127, 0.20);
				background: rgba(127, 127, 127, 0.06);
				cursor: pointer;
				transition: border-color 0.12s ease, background 0.12s ease;
			}
			.pw-bi-tok:hover {
				border-color: rgba(37, 99, 235, 0.48);
			}
			.pw-bi-tok.is-overridden {
				border-color: rgba(217, 119, 6, 0.55);
				background: rgba(245, 158, 11, 0.15);
				color: #b45309;
				text-decoration: line-through;
			}
			html[data-darkmode="true"] .pw-bi-tok.is-overridden,
			html[data-pw-dark="1"] .pw-bi-tok.is-overridden {
				color: #fcd34d;
			}
			.pw-bi-tok.is-hit {
				border-color: rgba(37, 99, 235, 0.55);
				background: rgba(37, 99, 235, 0.16);
				font-weight: 600;
			}
			.pw-bi-tok.is-dim { opacity: 0.30; }
			div.cbi-value.pw-cl-search-hit {
				box-shadow: 0 0 0 2px color-mix(in srgb, var(--pw-probed-accent, #2563eb) 42%%, transparent);
			}
			div.cbi-value.pw-cl-search-dim {
				opacity: 0.48;
			}
			#cbi-kwall div.cbi-value[id$="-direct_host"] textarea.cbi-input-textarea,
			#cbi-kwall div.cbi-value[id$="-direct_ip"] textarea.cbi-input-textarea,
			#cbi-kwall div.cbi-value[id$="-proxy_host"] textarea.cbi-input-textarea,
			#cbi-kwall div.cbi-value[id$="-proxy_ip"] textarea.cbi-input-textarea,
			#cbi-kwall div.cbi-value[id$="-block_host"] textarea.cbi-input-textarea,
			#cbi-kwall div.cbi-value[id$="-block_ip"] textarea.cbi-input-textarea {
				font-family: ui-monospace, SFMono-Regular, Menlo, Monaco, Consolas, monospace;
				font-size: 12.5px;
				line-height: 1.52;
				resize: vertical;
				box-sizing: border-box;
			}
			@media screen and (min-width: 880px) {
				#cbi-kwall .cbi-tabcontainer[data-tab="custom_list"][data-tab-active="true"],
				#cbi-kwall div.cbi-tabcontainer[id$=".custom_list"]:not([data-tab]):not([style*="none"]) {
					display: grid;
					grid-template-columns: repeat(2, minmax(0, 1fr));
					gap: 12px 16px;
					align-items: stretch;
				}
				#cbi-kwall .cbi-tabcontainer[data-tab="custom_list"][data-tab-active="true"] > .pw-cbi-fullwidth,
				#cbi-kwall div.cbi-tabcontainer[id$=".custom_list"]:not([data-tab]):not([style*="none"]) > .pw-cbi-fullwidth {
					grid-column: 1 / -1;
				}
				#cbi-kwall div.cbi-value[id$="-direct_host"],
				#cbi-kwall div.cbi-value[id$="-direct_ip"],
				#cbi-kwall div.cbi-value[id$="-proxy_host"],
				#cbi-kwall div.cbi-value[id$="-proxy_ip"],
				#cbi-kwall div.cbi-value[id$="-block_host"],
				#cbi-kwall div.cbi-value[id$="-block_ip"] {
					margin: 0 !important;
					padding: 12px 14px !important;
					border-radius: 9px;
					border: 1px solid var(--pw-sub-border, rgba(127, 127, 127, 0.22)) !important;
					background: var(--pw-sub-surface, rgba(127, 127, 127, 0.04)) !important;
					display: flex !important;
					flex-direction: column !important;
					align-items: stretch !important;
					box-sizing: border-box;
				}
				#cbi-kwall div.cbi-value[id$="-direct_host"],
				#cbi-kwall div.cbi-value[id$="-direct_ip"] {
					border-left: 3px solid #16a34a !important;
				}
				#cbi-kwall div.cbi-value[id$="-proxy_host"],
				#cbi-kwall div.cbi-value[id$="-proxy_ip"] {
					border-left: 3px solid var(--pw-accent, #2563eb) !important;
				}
				#cbi-kwall div.cbi-value[id$="-block_host"],
				#cbi-kwall div.cbi-value[id$="-block_ip"] {
					border-left: 3px solid #dc2626 !important;
				}
				#cbi-kwall div.cbi-value[id$="-direct_host"] > .cbi-value-title,
				#cbi-kwall div.cbi-value[id$="-direct_ip"] > .cbi-value-title,
				#cbi-kwall div.cbi-value[id$="-proxy_host"] > .cbi-value-title,
				#cbi-kwall div.cbi-value[id$="-proxy_ip"] > .cbi-value-title,
				#cbi-kwall div.cbi-value[id$="-block_host"] > .cbi-value-title,
				#cbi-kwall div.cbi-value[id$="-block_ip"] > .cbi-value-title {
					float: none !important;
					width: auto !important;
					max-width: none !important;
					text-align: left !important;
					padding: 0 0 7px 0 !important;
					margin: 0 !important;
					font-weight: 600;
				}
				#cbi-kwall div.cbi-value[id$="-direct_host"] > .cbi-value-field,
				#cbi-kwall div.cbi-value[id$="-direct_ip"] > .cbi-value-field,
				#cbi-kwall div.cbi-value[id$="-proxy_host"] > .cbi-value-field,
				#cbi-kwall div.cbi-value[id$="-proxy_ip"] > .cbi-value-field,
				#cbi-kwall div.cbi-value[id$="-block_host"] > .cbi-value-field,
				#cbi-kwall div.cbi-value[id$="-block_ip"] > .cbi-value-field {
					float: none !important;
					width: 100%% !important;
					max-width: none !important;
					margin: 0 !important;
					padding: 0 !important;
					display: flex;
					flex-direction: column;
					flex: 1 1 auto;
				}
				#cbi-kwall div.cbi-value[id$="-direct_host"] textarea.cbi-input-textarea,
				#cbi-kwall div.cbi-value[id$="-direct_ip"] textarea.cbi-input-textarea,
				#cbi-kwall div.cbi-value[id$="-proxy_host"] textarea.cbi-input-textarea,
				#cbi-kwall div.cbi-value[id$="-proxy_ip"] textarea.cbi-input-textarea,
				#cbi-kwall div.cbi-value[id$="-block_host"] textarea.cbi-input-textarea,
				#cbi-kwall div.cbi-value[id$="-block_ip"] textarea.cbi-input-textarea {
					min-height: 132px;
				}
			}
		</style>
		<input type="hidden" id="pw_reset_custom_lists" name="pw_reset_custom_lists" value="0" />
		<div class="pw-cl-toolbar">
			<div class="pw-cl-meta">
				<div class="pw-cl-chips">
					%s
					<span class="pw-cl-chip pw-cl-chip-dir">%s: <b id="pw_cl_sum_dir">%d</b></span>
					<span class="pw-cl-chip pw-cl-chip-prx">%s: <b id="pw_cl_sum_prx">%d</b></span>
					<span class="pw-cl-chip pw-cl-chip-blk">%s: <b id="pw_cl_sum_blk">%d</b></span>
				</div>
				<div class="pw-cl-sub">%s</div>
			</div>
			<div style="display:flex;flex-wrap:wrap;align-items:center;gap:8px;">
				<input id="pw_cl_search_inp" class="cbi-input-text" type="search" style="width:205px !important;min-width:150px;margin:0 !important;height:30px !important;min-height:30px !important;padding:2px 9px !important;font-size:12px;" placeholder="🔍 %s" oninput="window.pwFilterCustomLists && window.pwFilterCustomLists(false)" onkeydown="if(event.key==='Enter'){event.preventDefault();window.pwFilterCustomLists && window.pwFilterCustomLists(true);}" autocomplete="off" />
				<button type="button" class="btn cbi-button cbi-button-neutral" id="pw_bi_toggle_btn" style="margin:0 !important;" onclick="return window.pwToggleBuiltinBaseline && window.pwToggleBuiltinBaseline();">📦 <span id="pw_bi_toggle_lbl">%s</span><span id="pw_bi_hit_badge" style="display:none;margin-left:5px;font-weight:700;color:#2563eb;"></span></button>
				<button type="button" class="btn cbi-button cbi-button-neutral" style="margin:0 !important;" onclick="return window.pwFormatCustomLists && window.pwFormatCustomLists();">✨ %s</button>
				%s
			</div>
		</div>
		%s
		%s
		<script type="text/javascript">
			(function() {
				var CL_KEYS = ["direct_host", "direct_ip", "proxy_host", "proxy_ip", "block_host", "block_ip"];
				var TXT_VIEW_BI = %s;
				var TXT_HIDE_BI = %s;
				var TXT_RESET_TITLE = %s;
				var TXT_RESET_CL = %s;
				var TXT_CANCEL = %s;
				var TXT_CONFIRM = %s;
				var TXT_FMT_DONE = %s;
				var TXT_FMT_CLEAN = %s;

				window.pwToggleBuiltinBaseline = function() {
					var dr = document.getElementById("pw_builtin_rules_drawer");
					var lbl = document.getElementById("pw_bi_toggle_lbl");
					if (!dr) return false;
					var nextOpen = (dr.style.display === "none");
					dr.style.display = nextOpen ? "" : "none";
					if (lbl) lbl.textContent = nextOpen ? TXT_HIDE_BI : TXT_VIEW_BI;
					return false;
				};

				function execResetCustomLists() {
					var hid = document.getElementById("pw_reset_custom_lists");
					if (hid) hid.value = "1";
					var pageBtn = document.querySelector('.cbi-page-actions .cbi-button-apply, .cbi-page-actions input[name="cbi.apply"], .cbi-page-actions button[name="cbi.apply"], .cbi-page-actions .cbi-button-save, .cbi-page-actions input[name="cbi.save"]');
					if (pageBtn) {
						pageBtn.click();
					} else if (hid && hid.form) {
						hid.form.submit();
					}
				}

				window.pwResetCustomLists = function(ev) {
					if (ev && ev.stopPropagation) ev.stopPropagation();
					if (typeof window.pwConfirmModal === "function") {
						window.pwConfirmModal({
							title: TXT_RESET_TITLE,
							message: TXT_RESET_CL,
							confirmText: TXT_CONFIRM,
							cancelText: TXT_CANCEL,
							danger: true,
							onConfirm: execResetCustomLists
						});
						return false;
					}
					if (!window.confirm(TXT_RESET_CL)) return false;
					execResetCustomLists();
					return false;
				};

				function splitLineAndComment(raw) {
					var s = String(raw || "").replace(/[\t\u00A0\u3000]+/g, " ").trim();
					if (!s) return { body: "", cmt: "" };
					if (s.charAt(0) === "#") return { body: "", cmt: s };
					if (s.indexOf("regexp:") === 0) {
						var rm = s.match(/^(regexp:\S+)\s+(#.*)$/);
						return rm ? { body: rm[1].trim(), cmt: rm[2].trim() } : { body: s, cmt: "" };
					}
					if (/^[a-zA-Z][a-zA-Z0-9+.-]*:\/\//.test(s)) {
						var um = s.match(/^(\S+)\s+(#.*)$/);
						if (um) return { body: um[1].replace(/#.*$/, "").trim(), cmt: um[2].trim() };
						return { body: s.replace(/#.*$/, "").trim(), cmt: "" };
					}
					var m = s.match(/^([^#]*?)\s*(#.*)$/);
					return m ? { body: m[1].trim(), cmt: m[2].trim() } : { body: s, cmt: "" };
				}

				function sanitizeClientEntry(body, isIp) {
					if (!body) return "";
					if (isIp) {
						var ipm = body.match(/^([^/]+)\/(\d+)$/);
						if (ipm) {
							var plen = parseInt(ipm[2], 10);
							if ((ipm[1].indexOf(":") === -1 && plen === 32) || (ipm[1].indexOf(":") !== -1 && plen === 128)) {
								return ipm[1].toLowerCase();
							}
							return ipm[1].toLowerCase() + "/" + plen;
						}
						return body.toLowerCase();
					}
					if (/^(regexp:|keyword:|geosite:)/i.test(body)) {
						var colonIdx = body.indexOf(":");
						var pfx = body.slice(0, colonIdx + 1).toLowerCase();
						var rest = body.slice(colonIdx + 1).trim();
						return pfx + (pfx === "regexp:" ? rest : rest.toLowerCase());
					}
					var pfxOut = "";
					var h = body;
					if (/^full:/i.test(h)) {
						pfxOut = "full:";
						h = h.slice(5).trim();
					} else if (/^domain:/i.test(h)) {
						h = h.slice(7).trim();
					}
					h = h.replace(/^[a-zA-Z][a-zA-Z0-9+.-]*:\/\//, "").replace(/[/?#].*$/, "").replace(/^[^@]+@/, "");
					if (h.indexOf(":") !== -1 && h.charAt(0) !== "[") {
						h = h.replace(/:\d+$/, "");
					}
					h = h.replace(/^\*\./, "").replace(/^\.+|\.+$/g, "").toLowerCase();
					return h ? (pfxOut + h) : "";
				}

				function countActiveLines(txt) {
					if (!txt) return 0;
					var seen = Object.create(null);
					var n = 0;
					String(txt).split(/\r?\n/).forEach(function(raw) {
						var sp = splitLineAndComment(raw);
						if (!sp.body) return;
						var k = sp.body.indexOf("regexp:") === 0 ? sp.body : sp.body.toLowerCase();
						if (!seen[k]) { seen[k] = 1; n++; }
					});
					return n;
				}

				function syncCustomListCounts() {
					var map = {};
					CL_KEYS.forEach(function(k) {
						var ta = document.querySelector('textarea[id$=".' + k + '"]');
						var c = ta ? countActiveLines(ta.value) : 0;
						map[k] = c;
						var badge = document.querySelector('.pw-cl-cnt[data-cl-cnt="' + k + '"]');
						if (badge) badge.textContent = String(c);
					});
					var dEl = document.getElementById("pw_cl_sum_dir");
					var pEl = document.getElementById("pw_cl_sum_prx");
					var bEl = document.getElementById("pw_cl_sum_blk");
					if (dEl) dEl.textContent = String((map.direct_host || 0) + (map.direct_ip || 0));
					if (pEl) pEl.textContent = String((map.proxy_host || 0) + (map.proxy_ip || 0));
					if (bEl) bEl.textContent = String((map.block_host || 0) + (map.block_ip || 0));
				}

				function focusMatchingLine(ta, kwLow) {
					if (!ta || !kwLow) return;
					var val = ta.value || "";
					var idx = val.toLowerCase().indexOf(kwLow);
					if (idx === -1) return;
					var lineStart = val.lastIndexOf("\n", idx) + 1;
					var lineEnd = val.indexOf("\n", idx);
					if (lineEnd === -1) lineEnd = val.length;
					ta.focus();
					if (typeof ta.setSelectionRange === "function") {
						ta.setSelectionRange(lineStart, lineEnd);
					}
					var beforeLines = val.slice(0, lineStart).split("\n").length - 1;
					ta.scrollTop = Math.max(0, beforeLines * 19 - 38);
				}

				window.pwFilterCustomLists = function(jumpFirst) {
					var inp = document.getElementById("pw_cl_search_inp");
					var kw = inp ? (inp.value || "").trim().toLowerCase() : "";
					var firstHitTa = null;
					CL_KEYS.forEach(function(k) {
						var row = document.querySelector('div.cbi-value[id$="-' + k + '"]');
						var ta = document.querySelector('textarea[id$=".' + k + '"]');
						if (!row || !ta) return;
						var hitBadge = row.querySelector('.pw-cl-hit[data-cl-hit="' + k + '"]');
						if (!hitBadge) {
							var cntBadge = row.querySelector('.pw-cl-cnt[data-cl-cnt="' + k + '"]');
							if (cntBadge && cntBadge.parentNode) {
								hitBadge = document.createElement("span");
								hitBadge.className = "pw-cl-hit";
								hitBadge.setAttribute("data-cl-hit", k);
								hitBadge.onclick = function(e) {
									e.preventDefault();
									e.stopPropagation();
									focusMatchingLine(ta, (document.getElementById("pw_cl_search_inp")?.value || "").trim().toLowerCase());
								};
								cntBadge.parentNode.insertBefore(hitBadge, cntBadge.nextSibling);
							}
						}
						if (!kw) {
							row.classList.remove("pw-cl-search-hit", "pw-cl-search-dim");
							if (hitBadge) hitBadge.style.display = "none";
							return;
						}
						var hits = 0;
						String(ta.value || "").split(/\r?\n/).forEach(function(ln) {
							if (ln.toLowerCase().indexOf(kw) !== -1) hits++;
						});
						if (hits > 0) {
							if (!firstHitTa) firstHitTa = ta;
							row.classList.add("pw-cl-search-hit");
							row.classList.remove("pw-cl-search-dim");
							if (hitBadge) {
								hitBadge.textContent = "🎯 " + hits;
								hitBadge.style.display = "inline-flex";
							}
						} else {
							row.classList.remove("pw-cl-search-hit");
							row.classList.add("pw-cl-search-dim");
							if (hitBadge) hitBadge.style.display = "none";
						}
					});

					var biToks = document.querySelectorAll("#pw_builtin_rules_drawer .pw-bi-tok");
					var biHits = 0;
					for (var i = 0; i < biToks.length; i++) {
						var el = biToks[i];
						if (!kw) {
							el.classList.remove("is-hit", "is-dim");
						} else if ((el.getAttribute("data-bi-tok") || "").indexOf(kw) !== -1) {
							el.classList.add("is-hit");
							el.classList.remove("is-dim");
							biHits++;
						} else {
							el.classList.remove("is-hit");
							el.classList.add("is-dim");
						}
					}
					var biBadge = document.getElementById("pw_bi_hit_badge");
					if (biBadge) {
						if (kw && biHits > 0) {
							biBadge.textContent = "🎯 " + biHits;
							biBadge.style.display = "inline";
						} else {
							biBadge.style.display = "none";
						}
					}

					if (jumpFirst && firstHitTa) {
						focusMatchingLine(firstHitTa, kw);
					} else if (jumpFirst && !firstHitTa && biHits > 0) {
						var dr = document.getElementById("pw_builtin_rules_drawer");
						if (dr && dr.style.display === "none") window.pwToggleBuiltinBaseline();
					}
				};

				window.pwFormatCustomLists = function() {
					var cleanedCount = 0;
					var anyChanged = false;
					CL_KEYS.forEach(function(k) {
						var ta = document.querySelector('textarea[id$=".' + k + '"]');
						if (!ta) return;
						var isIp = /_ip$/.test(k);
						var rawLines = String(ta.value || "").replace(/\r\n/g, "\n").split("\n");
						var seen = Object.create(null);
						var out = [];
						rawLines.forEach(function(raw) {
							var sp = splitLineAndComment(raw);
							if (!sp.body) {
								if (sp.cmt) out.push(sp.cmt);
								else if (raw.trim() === "" && rawLines.length > 1) cleanedCount++;
								return;
							}
							var cleanBody = sanitizeClientEntry(sp.body, isIp);
							if (!cleanBody) { cleanedCount++; return; }
							var dedupKey = cleanBody.indexOf("regexp:") === 0 ? cleanBody : cleanBody.toLowerCase();
							if (seen[dedupKey]) {
								cleanedCount++;
								return;
							}
							seen[dedupKey] = 1;
							var formatted = sp.cmt ? (cleanBody + " " + sp.cmt) : cleanBody;
							if (formatted !== raw.trim()) anyChanged = true;
							out.push(formatted);
						});
						var nextVal = out.join("\n");
						if (nextVal !== ta.value.replace(/\r\n/g, "\n").replace(/\n+$/, "")) {
							ta.value = nextVal;
							anyChanged = true;
							ta.dispatchEvent(new Event("input", { bubbles: true }));
							ta.dispatchEvent(new Event("change", { bubbles: true }));
						}
					});
					syncCustomListCounts();
					window.pwFilterCustomLists(false);
					if (window.pwToast) {
						if (anyChanged || cleanedCount > 0) {
							window.pwToast(TXT_FMT_DONE.replace("%%d", String(Math.max(1, cleanedCount))), "ok");
						} else {
							window.pwToast(TXT_FMT_CLEAN, "info");
						}
					}
					return false;
				};

				document.addEventListener("DOMContentLoaded", function() {
					CL_KEYS.forEach(function(k) {
						var ta = document.querySelector('textarea[id$=".' + k + '"]');
						if (ta) {
							ta.addEventListener("input", function() {
								syncCustomListCounts();
								if (document.getElementById("pw_cl_search_inp")?.value) {
									window.pwFilterCustomLists(false);
								}
							});
						}
					});
				});
			})();
		</script>
	]],
	builtin_pill,
	xml.pcdata(translate("Custom Direct")), d_sum,
	xml.pcdata(translate("Custom Proxy")), p_sum,
	xml.pcdata(translate("Custom Block")), b_sum,
	xml.pcdata(translate("Essential direct & proxy baselines are built into KWall automatically; use the boxes below solely for your personal rules (Priority: Block > Direct > Proxy; custom entries automatically override built-in baselines).")),
	xml.pcdata(translate("Search custom or built-in entries...")),
	xml.pcdata(translate("View Built-in Baseline")),
	xml.pcdata(translate("Format & Deduplicate")),
	reset_btn,
	builtin_panel_html,
	dup_alert_html,
	api.jsonc.stringify(translate("View Built-in Baseline")) or '"View"',
	api.jsonc.stringify(translate("Hide Built-in Baseline")) or '"Hide"',
	api.jsonc.stringify(translate("Clear Custom Lists")) or '"Clear"',
	api.jsonc.stringify(translate("Clear all personal entries in the custom rule boxes below? Built-in baseline rules will remain active.")) or '"Confirm?"',
	api.jsonc.stringify(translate("Cancel")) or '"Cancel"',
	api.jsonc.stringify(translate("Confirm")) or '"Confirm"',
	api.jsonc.stringify(translate("Formatted & deduplicated custom rule lists (%d duplicate or blank lines cleaned).")) or '"Formatted"',
	api.jsonc.stringify(translate("All custom rule lists are already clean and deduplicated.")) or '"Clean"')
end

add_rule_file_option(
	s, "custom_list", "direct_host", "direct_host",
	translate("Direct Domains"),
	translate("One domain per line (supports inline # comments, full:, keyword:, regexp:, and geosite: tags). Matched traffic always connects directly."),
	6, validate_domain_lines, "example.cn # remark\ngeosite:cn",
	cl_counts.direct_host
)

add_rule_file_option(
	s, "custom_list", "direct_ip", "direct_ip",
	translate("Direct IPs / CIDRs"),
	translate("One IPv4/IPv6 address or CIDR per line (supports inline # comments). Matched destination IPs bypass proxy."),
	6, validate_ip_lines, "223.5.5.5 # AliDNS\n192.168.2.0/24",
	cl_counts.direct_ip
)

add_rule_file_option(
	s, "custom_list", "proxy_host", "proxy_host",
	translate("Proxy Domains"),
	translate("One domain per line (supports inline # comments, full:, keyword:, regexp:, and geosite: tags). Matched traffic is routed via proxy."),
	6, validate_domain_lines, "google.com\ngeosite:openai",
	cl_counts.proxy_host
)

add_rule_file_option(
	s, "custom_list", "proxy_ip", "proxy_ip",
	translate("Proxy IPs / CIDRs"),
	translate("One IPv4/IPv6 address or CIDR per line. Matched destination IPs are routed via proxy (explicit remote private subnets such as 10.8.0.0/16 automatically penetrate built-in RFC private direct exemptions)."),
	6, validate_ip_lines, "8.8.8.8\n10.8.0.0/16 # Remote VPN LAN",
	cl_counts.proxy_ip
)

add_rule_file_option(
	s, "custom_list", "block_host", "block_host",
	translate("Block Domains"),
	translate("One domain per line (supports inline # comments, full:, keyword:, regexp:, and geosite: tags). Matched requests are rejected immediately."),
	5, validate_domain_lines, "ads.example.com",
	cl_counts.block_host
)

add_rule_file_option(
	s, "custom_list", "block_ip", "block_ip",
	translate("Block IPs / CIDRs"),
	translate("One IPv4/IPv6 address or CIDR per line (supports inline # comments). Matched destination IPs are dropped."),
	5, validate_ip_lines, "",
	cl_counts.block_ip
)


-- [[ Tab 2: Zero-Dependency .srs Rule-Set Inspector & Bidirectional Reverse Lookup ]] --
local o_srs_view = s:taboption("srs_view", DummyValue, "_srs_inspector_panel", "")
o_srs_view.template = m:template_path("/cbi/fullwidth_html")
o_srs_view.rawhtml = true
o_srs_view.write = function() end
o_srs_view.remove = function() end
o_srs_view.cfgvalue = function()
	local i18n_tbl = {
		url = api.url("srs_inspector"),
		shunt_url = api.url("simple_shunt"),
		cached_srs = translate("Cached .srs"),
		base_files = translate("Base Rule Files"),
		cached_grp = translate("Cached Sing-Box .srs Rule-Sets"),
		uncached_grp = translate("Available Catalog .srs (Fetch on Demand)"),
		not_cached = translate("Not cached"),
		add_shunt = translate("Add to Shunt"),
		exists = translate("Exists"),
		added = translate("Added"),
		scanning = translate("Scanning rule lists and decompiling cached .srs files..."),
		matches = translate("Matches"),
		scanned_cnt = translate("Scanned cached .srs"),
		no_match = translate("No match found in Custom/Built-in lists, Stock lists, or locally cached .srs files."),
		sec_custom = translate("Custom & Built-in Baseline Lists"),
		sec_shunt = translate("Simple Shunt Inline Rules"),
		sec_stock = translate("Base Rule Libraries"),
		sec_srs = translate("Matched Sing-Box .srs Rule-Sets"),
		dl_decomp = translate("Downloading & decompiling .srs..."),
		decomp = translate("Decompiling rule-set..."),
		fetch_inspect = translate("Fetch & Inspect"),
		total = translate("Total"),
		filtered = translate("Filtered"),
		trunc_tip = translate("Showing first 500 entries; enter a filter keyword above to narrow down."),
		clean_orphans = translate("Clean Orphan Cache"),
		orphans_cleaned = translate("Cleaned orphan cache files:"),
	}
	local cfg_json = (api.jsonc.stringify(i18n_tbl) or "{}"):gsub("</", "<\\/")
	return table.concat({
		[===[<style>
			.pw-sri-wrap { display: flex; flex-direction: column; gap: 12px; margin-bottom: 6px; }
			.pw-sri-grid { display: grid; grid-template-columns: repeat(auto-fit, minmax(300px, 1fr)); gap: 12px; }
			.pw-sri-card { padding: 13px 15px; border-radius: 10px; border: 1px solid var(--pw-sub-border, rgba(127,127,127,0.24)); background: var(--pw-sub-surface, rgba(127,127,127,0.04)); }
			.pw-sri-title { font-weight: 700; font-size: 13.5px; margin-bottom: 4px; display: flex; align-items: center; justify-content: space-between; gap: 8px; }
			.pw-sri-desc { font-size: 12px; opacity: 0.78; margin-bottom: 10px; line-height: 1.45; }
			.pw-sri-row { display: flex; flex-wrap: wrap; align-items: center; gap: 6px; }
			.pw-sri-res { padding: 13px 15px; border-radius: 10px; border: 1px solid var(--pw-sub-border, rgba(127,127,127,0.24)); background: var(--pw-card-bg, rgba(127,127,127,0.03)); }
			.pw-sri-hit-sec { margin-top: 10px; }
			.pw-sri-hit-hdr { font-size: 12px; font-weight: 700; opacity: 0.78; margin-bottom: 6px; }
			.pw-sri-hit-list { display: flex; flex-wrap: wrap; gap: 6px; }
			.pw-sri-hit { display: inline-flex; flex-wrap: wrap; align-items: center; gap: 6px; padding: 5px 10px; border-radius: 8px; border: 1px solid rgba(127,127,127,0.26); background: rgba(127,127,127,0.05); font-size: 12px; }
			.pw-sri-pre { width: 100%; box-sizing: border-box; margin-top: 8px; padding: 10px 12px; border-radius: 8px; border: 1px solid rgba(127,127,127,0.26); background: rgba(15,23,42,0.04); color: inherit; font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace; font-size: 12px; line-height: 1.5; max-height: 420px; overflow: auto; white-space: pre; }
			html[data-darkmode="true"] .pw-sri-pre, html[data-pw-dark="1"] .pw-sri-pre { background: rgba(15,23,42,0.55); }
		</style>
		<div class="pw-sri-wrap">
			<div class="pw-sri-grid">
				<div class="pw-sri-card">
					<div class="pw-sri-title"><span>🔍 ]===], xml.pcdata(translate("Reverse Lookup (Domain / IP → Rule-Sets)")), [===[</span><span style="display:inline-flex;align-items:center;gap:6px;"><span id="pw_sri_cat_badge" class="pw-pill pw-pill-slate" style="font-size:11px;"></span><button type="button" id="pw_sri_clean_btn" class="btn cbi-button cbi-button-neutral" style="display:none;margin:0 !important;padding:1px 8px;font-size:11px;" onclick="window.pwSriCleanOrphans(this)"></button></span></div>
					<div class="pw-sri-desc">]===], xml.pcdata(translate("Enter any domain or IPv4/IPv6 address to check which Custom/Built-in lists, Stock lists, locally cached .srs rule-sets, and Simple Shunt rules contain it.")), [===[</div>
					<div class="pw-sri-row">
						<input type="search" id="pw_sri_lookup_inp" class="cbi-input-text" style="flex:1 1 190px;min-width:160px;margin:0 !important;" placeholder="api.openai.com / 91.108.56.1 / ip-api.com" />
						<button type="button" id="pw_sri_lookup_btn" class="btn cbi-button cbi-button-apply" style="margin:0 !important;" onclick="window.pwSriLookup()">]===], xml.pcdata(translate("Lookup")), [===[</button>
					</div>
				</div>
				<div class="pw-sri-card">
					<div class="pw-sri-title"><span>📦 ]===], xml.pcdata(translate("Decompile & Preview (.srs / Stock List)")), [===[</span></div>
					<div class="pw-sri-desc">]===], xml.pcdata(translate("Select a cached .srs rule-set or stock list (or download an uncached .srs on demand) to inspect its exact compiled domains and CIDRs via Sing-Box.")), [===[</div>
					<div class="pw-sri-row">
						<select id="pw_sri_target_sel" class="cbi-input-select" style="flex:1.4 1 180px;min-width:160px;margin:0 !important;"><option value="">]===], xml.pcdata(translate("Loading rule-sets...")), [===[</option></select>
						<input type="search" id="pw_sri_filter_inp" class="cbi-input-text" style="flex:1 1 120px;min-width:110px;margin:0 !important;" placeholder="]===], xml.pcdata(translate("Filter entries...")), [===[" />
						<button type="button" id="pw_sri_extract_btn" class="btn cbi-button cbi-button-action" style="margin:0 !important;" onclick="window.pwSriExtract(false)">]===], xml.pcdata(translate("Inspect")), [===[</button>
					</div>
				</div>
			</div>
			<div id="pw_sri_output" class="pw-sri-res" style="display:none;"></div>
		</div>
		<script type="text/javascript">(function(){
			var T = ]===], cfg_json, [===[;
			var SRI_URL = T.url;
			var SHUNT_HREF = T.shunt_url;
			var sriCatalog = { items: [], stocks: [], shunt_rules: [], loaded: false };
			function esc(s) {
				return String(s == null ? "" : s).replace(/[&<>"']/g, function(c) {
					return ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", "\"": "&quot;", "'": "&#39;" })[c];
				});
			}
			function fmtKB(b) {
				b = Number(b) || 0;
				if (b <= 0) return "";
				return b >= 1048576 ? ((b / 1048576).toFixed(1) + " MB") : (Math.max(1, Math.round(b / 1024)) + " KB");
			}
			function loadCatalog() {
				fetch(SRI_URL + "?action=catalog").then(function(r) { return r.json(); }).then(function(res) {
					if (!res || !res.ok) return;
					sriCatalog = res;
					sriCatalog.loaded = true;
					var cachedCnt = 0;
					(res.items || []).forEach(function(it) { if (it.cached) cachedCnt++; });
					var bdg = document.getElementById("pw_sri_cat_badge");
					if (bdg) bdg.textContent = T.cached_srs + ": " + cachedCnt;
					var cbtn = document.getElementById("pw_sri_clean_btn");
					if (cbtn) {
						var oc = Number(res.orphan_count) || 0;
						if (oc > 0) {
							cbtn.style.display = "inline-block";
							cbtn.textContent = "🧹 " + T.clean_orphans + " (" + oc + (res.orphan_bytes ? (" · " + fmtKB(res.orphan_bytes)) : "") + ")";
						} else {
							cbtn.style.display = "none";
						}
					}
					var sel = document.getElementById("pw_sri_target_sel");
					if (!sel) return;
					var html = "";
					if (res.stocks && res.stocks.length) {
						html += '<optgroup label="' + esc(T.base_files) + '">';
						res.stocks.forEach(function(st) {
							html += '<option value="' + esc(st.key) + '">📄 ' + esc(st.label) + ' (' + fmtKB(st.size) + ')</option>';
						});
						html += '</optgroup>';
					}
					var cachedHtml = "", uncachedHtml = "";
					(res.items || []).forEach(function(it) {
						var refTag = (it.refs && it.refs.length) ? " ★" : "";
						if (it.cached) {
							cachedHtml += '<option value="' + esc(it.key) + '">✓ ' + esc(it.label) + ' (' + fmtKB(it.size) + ')' + refTag + '</option>';
						} else {
							uncachedHtml += '<option value="' + esc(it.key) + '">⬇ ' + esc(it.label) + ' [' + esc(T.not_cached) + ']' + refTag + '</option>';
						}
					});
					if (cachedHtml) html += '<optgroup label="' + esc(T.cached_grp) + '">' + cachedHtml + '</optgroup>';
					if (uncachedHtml) html += '<optgroup label="' + esc(T.uncached_grp) + '">' + uncachedHtml + '</optgroup>';
					sel.innerHTML = html;
				}).catch(function() {});
			}
			function buildBindSelectHtml(rsKey) {
				var rules = sriCatalog.shunt_rules || [];
				if (!rules.length || !rsKey || rsKey.indexOf("geo") !== 0) return "";
				var opts = rules.map(function(r) {
					return '<option value="' + esc(r.id) + '">' + esc(r.remarks) + '</option>';
				}).join("");
				return '<span style="display:inline-flex;align-items:center;gap:4px;margin-left:4px;">'
					+ '<select class="cbi-input-select" style="width:auto!important;min-width:110px;padding:1px 6px;font-size:11.5px;margin:0!important;">' + opts + '</select>'
					+ '<button type="button" class="btn cbi-button cbi-button-add" style="margin:0!important;padding:1px 8px;font-size:11.5px;" data-rs="' + esc(rsKey) + '" onclick="window.pwSriBindRule(this)">+ ' + esc(T.add_shunt) + '</button></span>';
			}
			window.pwSriCleanOrphans = function(btn) {
				if (!btn) return;
				btn.disabled = true;
				var fd = new FormData();
				fd.append("action", "clean_orphans");
				fetch(SRI_URL, { method: "POST", body: fd }).then(function(r) { return r.json(); }).then(function(res) {
					btn.disabled = false;
					if (!res || !res.ok) return;
					var msg = T.orphans_cleaned + " " + (res.deleted_count || 0) + (res.freed_bytes ? (" (" + fmtKB(res.freed_bytes) + ")") : "");
					if (window.pwToast) window.pwToast(msg, "ok");
					loadCatalog();
				}).catch(function() { btn.disabled = false; });
			};
			window.pwSriBindRule = function(btn) {
				if (!btn) return;
				var rsKey = btn.getAttribute("data-rs") || "";
				var wrap = btn.parentNode;
				var sel = wrap && wrap.querySelector("select");
				if (!sel || !sel.value || !rsKey) return;
				btn.disabled = true;
				var fd = new FormData();
				fd.append("action", "bind_rule");
				fd.append("rule_id", sel.value);
				fd.append("rs_key", rsKey);
				fetch(SRI_URL, { method: "POST", body: fd }).then(function(r) { return r.json(); }).then(function(res) {
					btn.disabled = false;
					if (!res || !res.ok) { alert((res && res.message) || "Error"); return; }
					btn.textContent = "✓ " + (res.already ? T.exists : T.added);
					loadCatalog();
				}).catch(function() { btn.disabled = false; });
			};
			window.pwSriLookup = function() {
				var inp = document.getElementById("pw_sri_lookup_inp");
				var btn = document.getElementById("pw_sri_lookup_btn");
				var out = document.getElementById("pw_sri_output");
				if (!inp || !out) return;
				var v = (inp.value || "").trim();
				if (!v) { inp.focus(); return; }
				btn.disabled = true;
				out.style.display = "block";
				out.innerHTML = '<span style="opacity:0.75;font-size:12.5px;">⏳ ' + esc(T.scanning) + '</span>';
				fetch(SRI_URL + "?action=lookup&value=" + encodeURIComponent(v)).then(function(r) { return r.json(); }).then(function(res) {
					btn.disabled = false;
					if (!res || !res.ok) {
						out.innerHTML = '<span style="color:#dc2626;font-weight:600;">' + esc((res && res.message) || "Error") + '</span>';
						return;
					}
					if (res.shunt_rules) sriCatalog.shunt_rules = res.shunt_rules;
					var totalHits = (res.hits_custom || []).length + (res.hits_shunt || []).length + (res.hits_stock || []).length + (res.hits_srs || []).length;
					var h = '<div style="display:flex;flex-wrap:wrap;align-items:center;justify-content:space-between;gap:8px;">'
						+ '<div><b>🔎 ' + esc(res.query) + '</b> <span class="pw-pill pw-pill-blue" style="font-size:11px;">' + esc(res.query_type) + '</span> '
						+ '<span class="pw-pill ' + (totalHits > 0 ? 'pw-pill-green' : 'pw-pill-slate') + '" style="font-size:11px;">' + esc(T.matches) + ': ' + totalHits + '</span></div>'
						+ '<span style="font-size:11.5px;opacity:0.72;">' + esc(T.scanned_cnt) + ': ' + (res.scanned_srs || 0) + '</span></div>';
					if (totalHits === 0) {
						h += '<div style="margin-top:10px;font-size:12.5px;opacity:0.8;">' + esc(T.no_match) + '</div>';
					}
					if (res.hits_custom && res.hits_custom.length) {
						h += '<div class="pw-sri-hit-sec"><div class="pw-sri-hit-hdr">1. ' + esc(T.sec_custom) + '</div><div class="pw-sri-hit-list">';
						res.hits_custom.forEach(function(it) {
							h += '<div class="pw-sri-hit"><b>' + esc(it.source) + '</b><code>' + esc(it.matched) + '</code></div>';
						});
						h += '</div></div>';
					}
					if (res.hits_shunt && res.hits_shunt.length) {
						h += '<div class="pw-sri-hit-sec"><div class="pw-sri-hit-hdr">2. ' + esc(T.sec_shunt) + '</div><div class="pw-sri-hit-list">';
						res.hits_shunt.forEach(function(it) {
							h += '<div class="pw-sri-hit"><a href="' + SHUNT_HREF + '" style="font-weight:700;">🔀 ' + esc(it.remarks) + '</a><code>' + esc(it.matched) + '</code></div>';
						});
						h += '</div></div>';
					}
					if (res.hits_stock && res.hits_stock.length) {
						h += '<div class="pw-sri-hit-sec"><div class="pw-sri-hit-hdr">3. ' + esc(T.sec_stock) + '</div><div class="pw-sri-hit-list">';
						res.hits_stock.forEach(function(it) {
							h += '<div class="pw-sri-hit"><b>📄 ' + esc(it.source) + '</b><code>' + esc(it.matched) + '</code></div>';
						});
						h += '</div></div>';
					}
					if (res.hits_srs && res.hits_srs.length) {
						h += '<div class="pw-sri-hit-sec"><div class="pw-sri-hit-hdr">4. ' + esc(T.sec_srs) + '</div><div class="pw-sri-hit-list">';
						res.hits_srs.forEach(function(it) {
							var refBadges = (it.refs || []).map(function(rf) {
								return '<a href="' + SHUNT_HREF + '" class="pw-pill pw-pill-purple" style="font-size:11px;text-decoration:none;">✓ ' + esc(rf.remarks) + '</a>';
							}).join(" ");
							h += '<div class="pw-sri-hit">'
								+ '<a href="javascript:void(0)" style="font-weight:700;" data-k="' + esc(it.key) + '" onclick="window.pwSriJumpExtract(this.getAttribute(\'data-k\'))">📦 ' + esc(it.key) + '</a>'
								+ '<code>' + esc(it.matched) + '</code> ' + refBadges + buildBindSelectHtml(it.key) + '</div>';
						});
						h += '</div></div>';
					}
					out.innerHTML = h;
				}).catch(function() { btn.disabled = false; out.innerHTML = '<span style="color:#dc2626;">Network Error</span>'; });
			};
			window.pwSriJumpExtract = function(key) {
				var sel = document.getElementById("pw_sri_target_sel");
				if (sel && key) sel.value = key;
				window.pwSriExtract(false);
			};
			window.pwSriExtract = function(allowDl) {
				var sel = document.getElementById("pw_sri_target_sel");
				var flt = document.getElementById("pw_sri_filter_inp");
				var btn = document.getElementById("pw_sri_extract_btn");
				var out = document.getElementById("pw_sri_output");
				if (!sel || !sel.value || !out) return;
				var target = sel.value;
				var kw = (flt && flt.value || "").trim();
				btn.disabled = true;
				out.style.display = "block";
				out.innerHTML = '<span style="opacity:0.75;font-size:12.5px;">⏳ ' + esc(allowDl ? T.dl_decomp : T.decomp) + '</span>';
				fetch(SRI_URL + "?action=extract&target=" + encodeURIComponent(target) + "&filter=" + encodeURIComponent(kw) + (allowDl ? "&download=1" : ""))
					.then(function(r) { return r.json(); }).then(function(res) {
						btn.disabled = false;
						if (!res || !res.ok) {
							if (res && res.need_download) {
								out.innerHTML = '<div style="display:flex;flex-wrap:wrap;align-items:center;gap:10px;"><span>' + esc(res.message) + '</span>'
									+ '<button type="button" class="btn cbi-button cbi-button-apply" style="margin:0!important;" onclick="window.pwSriExtract(true)">⬇ ' + esc(T.fetch_inspect) + '</button></div>';
								return;
							}
							out.innerHTML = '<span style="color:#dc2626;font-weight:600;">' + esc((res && res.message) || "Error") + '</span>';
							return;
						}
						if (allowDl) loadCatalog();
						var tc = res.type_counts || {};
						var pills = [];
						["domain", "domain_suffix", "domain_keyword", "domain_regex", "ip_cidr"].forEach(function(k) {
							if (tc[k] > 0) pills.push('<span class="pw-pill pw-pill-slate" style="font-size:11px;">' + k + ': ' + tc[k] + '</span>');
						});
						var refBadges = (res.refs || []).map(function(rf) {
							return '<a href="' + SHUNT_HREF + '" class="pw-pill pw-pill-purple" style="font-size:11px;text-decoration:none;">✓ ' + esc(rf.remarks) + '</a>';
						}).join(" ");
						var h = '<div style="display:flex;flex-wrap:wrap;align-items:center;justify-content:space-between;gap:8px;">'
							+ '<div style="display:flex;flex-wrap:wrap;align-items:center;gap:6px;"><b>📦 ' + esc(res.target) + '</b> '
							+ '<span class="pw-pill pw-pill-green" style="font-size:11px;">' + esc(T.total) + ': ' + (res.total || 0) + '</span> '
							+ (kw ? ('<span class="pw-pill pw-pill-blue" style="font-size:11px;">' + esc(T.filtered) + ': ' + (res.matched || 0) + '</span> ') : '')
							+ pills.join(" ") + ' ' + refBadges + '</div>' + buildBindSelectHtml(res.target) + '</div>';
						if (res.truncated) {
							h += '<div style="margin-top:6px;font-size:11.5px;opacity:0.74;">' + esc(T.trunc_tip) + '</div>';
						}
						h += '<pre class="pw-sri-pre">' + esc((res.entries || []).join("\n") || "(empty)") + '</pre>';
						out.innerHTML = h;
					}).catch(function() { btn.disabled = false; out.innerHTML = '<span style="color:#dc2626;">Network Error</span>'; });
			};
			document.addEventListener("DOMContentLoaded", function() {
				loadCatalog();
				var li = document.getElementById("pw_sri_lookup_inp");
				if (li) {
					li.addEventListener("keydown", function(e) { if (e.key === "Enter") { e.preventDefault(); e.stopPropagation(); window.pwSriLookup(); } });
					try {
						var initQ = new URLSearchParams(window.location.search).get("q") || "";
						if (initQ.trim()) {
							li.value = initQ.trim();
							setTimeout(function() { window.pwSriLookup(); }, 40);
						}
					} catch (e) {}
				}
				var fi = document.getElementById("pw_sri_filter_inp");
				if (fi) fi.addEventListener("keydown", function(e) { if (e.key === "Enter") { e.preventDefault(); e.stopPropagation(); window.pwSriExtract(false); } });
			});
		})();</script>]===]
	})
end

-- [[ Tab 2: Rule Library Status, Auto Update & Collapsible Custom Source URLs ]] --
if is_simple_takeover_active then
	local spl_rs_url = api.url("simple_shunt") .. "?tab=params"
	local o_ru_tip = s:taboption("rule_update", DummyValue, "_rule_update_simple_tip", "")
	o_ru_tip.template = m:template_path("/cbi/fullwidth_html")
	o_ru_tip.rawhtml = true
	o_ru_tip.cfgvalue = function()
		return string.format([[
			<div class="alert-message notice pw-inline-alert">
				<div class="pw-alert-body"><b>%s</b>：%s
				<a href="%s" style="margin-left:6px;font-weight:600;text-decoration:underline;white-space:nowrap;">%s →</a></div>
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
o.parse = function(self, section, novld)
	if novld or self.map:formvalue("pw_rule_flags_present") ~= "1" then
		return
	end
	for _, k in ipairs({ "gfwlist", "chnroute", "chnroute6", "chnlist", "geosite" }) do
		local opt = k .. "_update"
		local fval = (self.map:formvalue("cbid." .. self.config .. "." .. section .. "." .. opt) == "1") and "1" or "0"
		local cur = tostring(self.map:get(section, opt) or "0")
		if fval ~= cur then
			self.map:set(section, opt, fval)
			self.section.changed = true
			self.map.changed = true
		end
	end
end

o = s:taboption("rule_update", ListValue, "update_week_mode", translate("Auto Update Mode"),
	translate("Automatically syncs checked rules in the background after cold boot if never synced online or past the scheduled interval."))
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
api.preserve_when_hidden(o, "update_week_mode", { "7", "1" })
o.cfgvalue = function(self, section)
	local v = api.trim(tostring(self.map:get(section, self.option) or ""))
	return (v ~= "") and v or "06:30"
end

o = s:taboption("rule_update", ListValue, "update_interval_mode", translate("Update Interval"))
o:value("6", translate("Every 6 hours"))
o:value("12", translate("Every 12 hours"))
o.default = "12"
o.forcewrite = true
o:depends("update_week_mode", "8")
api.preserve_when_hidden(o, "update_week_mode", "8")
o.cfgvalue = function(self, section)
	local v = tostring(self.map:get(section, self.option) or "")
	return (v == "6" or v == "12") and v or "12"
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
			html[data-darkmode="true"] .pw-rs-drawer,
			html[data-pw-dark="1"] .pw-rs-drawer {
				border-color: rgba(255, 255, 255, 0.14);
				background: rgba(255, 255, 255, 0.04);
			}
			html[data-darkmode="true"] .pw-rs-drawer:hover,
			html[data-pw-dark="1"] .pw-rs-drawer:hover {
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
			html[data-darkmode="true"] .pw-rs-pill-custom,
			html[data-pw-dark="1"] .pw-rs-pill-custom {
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
				function execResetRuleSources() {
					var hid = document.getElementById("pw_reset_rule_sources");
					if (hid) hid.value = "1";
					var pageBtn = document.querySelector('.cbi-page-actions .cbi-button-apply, .cbi-page-actions input[name="cbi.apply"], .cbi-page-actions button[name="cbi.apply"], .cbi-page-actions .cbi-button-save, .cbi-page-actions input[name="cbi.save"]');
					if (pageBtn) {
						pageBtn.click();
					} else if (hid && hid.form) {
						hid.form.submit();
					}
				}
				window.pwResetRuleSources = function(ev) {
					if (ev && ev.stopPropagation) ev.stopPropagation();
					if (typeof window.pwConfirmModal === "function") {
						window.pwConfirmModal({
							title: document.getElementById("pw_rs_reset_btn")?.textContent || "Reset",
							message: TXT_CONFIRM_RESET,
							onConfirm: execResetRuleSources
						});
						return false;
					}
					if (!window.confirm(TXT_CONFIRM_RESET)) return false;
					execResetRuleSources();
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

local geosite_desc = translate("Used to expand geosite: tags in Custom Rule Lists and Simple Shunt Hybrid Mode.")
o = s:taboption("rule_update", Value, "geosite_url", translate("Geosite Update URL"), geosite_desc)
o:value("https://github.com/Loyalsoldier/v2ray-rules-dat/releases/latest/download/geosite.dat", "Loyalsoldier/geosite" .. rec_tag)
o:value("https://github.com/MetaCubeX/meta-rules-dat/releases/latest/download/geosite.dat", "MetaCubeX/geosite")
o.default = DEFAULT_RULE_SOURCES.geosite_url
o.rmempty = false
o.validate = validate_http_url

m.on_before_save = function(self)
	local r_sid = "@global_rules[0]"
	self.uci:foreach(self.config, "global_rules", function(sec)
		if sec and sec[".name"] then
			r_sid = sec[".name"]
			return false
		end
	end)
	if http.formvalue("pw_reset_custom_lists") == "1" then
		fs.mkdirr(rule_dir)
		for _, fn in ipairs(CUSTOM_LIST_FILES) do
			fs.writefile(rule_dir .. fn, "")
		end
		fs.writefile(rule_dir .. ".builtin_migrated", "1\n")
		touch_rule_delta(self, r_sid)
	end
	if http.formvalue("pw_reset_rule_sources") == "1" then
		for _, k in ipairs({ "gfwlist_url", "chnroute_url", "chnroute6_url", "chnlist_url" }) do
			if self.uci.set_list then
				self.uci:set_list(self.config, r_sid, k, DEFAULT_RULE_SOURCES[k])
			else
				self:set(r_sid, k, DEFAULT_RULE_SOURCES[k])
			end
		end
		self:set(r_sid, "geosite_url", DEFAULT_RULE_SOURCES.geosite_url)
		self.changed = true
	end
end

return api.return_map(m)
