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

local function touch_rule_delta(map_obj, sec_id)
	map_obj.changed = true
	if sec_id then
		map_obj:set(sec_id, "last_mod", tostring(os.time()))
	end
end

local function canonicalize_rule_file_content(raw_val, validator)
	local normalized = tostring(raw_val or ""):gsub("\r\n", "\n")
	if validator == validate_domain_lines then
		normalized = normalize_domain_text(normalized)
	elseif validator == validate_ip_lines then
		normalized = normalize_ip_text(normalized)
	end
	if normalized ~= "" and normalized:sub(-1) ~= "\n" then
		normalized = normalized .. "\n"
	end
	return normalized
end

local function read_rule_file_with_stock_fallback(fpath, file_name)
	local v = fs.readfile(fpath)
	if v ~= nil then return v end
	if file_name == "domains_excluded" then
		return fs.readfile(stock_rule_dir .. file_name) or ""
	end
	return ""
end

local function compute_rule_file_cas_md5(fpath, validator, file_name)
	local raw = read_rule_file_with_stock_fallback(fpath, file_name)
	return api.md5_string(canonicalize_rule_file_content(raw, validator))
end

local _cas_meta_list = {}

local function add_rule_file_option(sec, tab, opt_name, file_name, title, desc, rows, validator, placeholder, init_cnt)
	local fpath = rule_dir .. file_name
	_cas_meta_list[#_cas_meta_list + 1] = { opt = opt_name, fpath = fpath, validator = validator, file_name = file_name }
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
		return read_rule_file_with_stock_fallback(fpath, file_name)
	end
	o.write = function(self, section, value)
		if http.formvalue("pw_reset_custom_lists") == "1" then
			return
		end
		local normalized = canonicalize_rule_file_content(value, validator)
		local base_md5 = api.trim(http.formvalue("pw_cl_base_md5_" .. opt_name) or "")
		local sub_md5 = api.md5_string(normalized)
		-- If user did NOT modify this specific textarea since page load, never overwrite concurrent Quick Pin changes on disk!
		if base_md5 ~= "" and sub_md5 == base_md5 then
			return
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
		local base_md5 = api.trim(http.formvalue("pw_cl_base_md5_" .. opt_name) or "")
		local empty_md5 = api.md5_string("")
		if base_md5 ~= "" and base_md5 == empty_md5 then
			return
		end
		local prev = fs.readfile(fpath) or ""
		if prev ~= "" then
			fs.mkdirr(rule_dir)
			fs.writefile(fpath, "")
			touch_rule_delta(self.map, sec.section)
		end
	end
	o.validate = function(self, value)
		if validator then
			local ok_v, err_v = validator(self, value)
			if ok_v == nil then
				return nil, err_v
			end
		end
		if http.formvalue("pw_reset_custom_lists") == "1" then
			return value or ""
		end
		local base_md5 = api.trim(http.formvalue("pw_cl_base_md5_" .. opt_name) or "")
		if base_md5 ~= "" then
			local norm_sub = canonicalize_rule_file_content(value, validator)
			local sub_md5 = api.md5_string(norm_sub)
			if sub_md5 ~= base_md5 then
				local disk_md5 = compute_rule_file_cas_md5(fpath, validator, file_name)
				if disk_md5 ~= base_md5 and disk_md5 ~= sub_md5 then
					return nil, string.format(translate("Concurrent update detected on %s (modified in another tab or via Quick Pin). Copy your new lines and refresh this page before saving so recent entries are not overwritten."), file_name)
				end
			end
		end
		return value or ""
	end
	return o
end

s = m:section(NamedSection, "@global_rules[0]", "global_rules")

s:tab("custom_list", translate("Custom Rule Lists"))
s:tab("srs_view", translate("Rule-Set Inspector"))
do
	local cas_dv = s:taboption("custom_list", DummyValue, "_pw_cl_cas_tokens")
	cas_dv.rawhtml = true
	cas_dv.template = "kwall/cbi/fullwidth_html"
	cas_dv.cfgvalue = function()
		local inputs = {}
		for _, it in ipairs(_cas_meta_list) do
			local h = compute_rule_file_cas_md5(it.fpath, it.validator, it.file_name)
			inputs[#inputs + 1] = string.format('<input type="hidden" name="pw_cl_base_md5_%s" value="%s" />', xml.pcdata(it.opt), xml.pcdata(h))
		end
		return '<div style="display:none;">' .. table.concat(inputs) .. '</div>'
	end
end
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
			#cbi-kwall div.cbi-value[id$="-block_ip"] textarea.cbi-input-textarea,
			#cbi-kwall div.cbi-value[id$="-domains_excluded"] textarea.cbi-input-textarea {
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
				#cbi-kwall div.cbi-value[id$="-block_ip"],
				#cbi-kwall div.cbi-value[id$="-domains_excluded"] {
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
				#cbi-kwall div.cbi-value[id$="-domains_excluded"] {
					grid-column: 1 / -1;
					border-left: 3px solid #7c3aed !important;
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
				var CL_KEYS = ["direct_host", "direct_ip", "proxy_host", "proxy_ip", "block_host", "block_ip", "domains_excluded"];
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

add_rule_file_option(
	s, "custom_list", "domains_excluded", "domains_excluded",
	translate("FakeIP Real-IP Whitelist (domains_excluded)"),
	translate("Domains listed here always bypass FakeIP (198.18.0.0/16) and resolve real IPs directly, preventing IoT certificate validation failures (Mijia), Apple Push delays, and game STUN/NAT errors."),
	5, validate_domain_lines, "io.mi.com # Mijia IoT\ncourier.push.apple.com # Apple APNs",
	cl_counts.domains_excluded
)

do
	local o_cl_assist = s:taboption("custom_list", DummyValue, "_pw_cl_editor_assist", "")
	o_cl_assist.rawhtml = true
	o_cl_assist.template = "kwall/cbi/fullwidth_html"
	o_cl_assist.cfgvalue = function()
		local cfg_json = (api.jsonc.stringify({
			clean_btn = translate("Clean URLs & Dedup"),
			preset_mijia = translate("+ Mijia IoT"),
			preset_apple = translate("+ Apple Push"),
			preset_stun = translate("+ Game STUN"),
			preset_ntp = translate("+ NTP Time"),
			added_preset = translate("Appended preset entries"),
			already_has = translate("All preset entries already exist"),
			line_lbl = translate("Line"),
			err_url = translate("contains URL scheme/path (click Clean URLs & Dedup)"),
			err_regex = translate("unbalanced parentheses/brackets in regexp:"),
			err_cidr = translate("invalid IP or CIDR prefix length"),
			err_dom = translate("invalid domain syntax"),
			fix_now = translate("Auto-Clean"),
		}) or "{}"):gsub("</", "<\\/")
		return [===[
		<style>
			.pw-ta-assist-bar { display:flex; flex-wrap:wrap; align-items:center; gap:4px; margin:0 0 6px 0; }
			.pw-ta-chip {
				padding: 1px 7px; border-radius: 99px; font-size: 11px; line-height: 1.5;
				border: 1px solid var(--pw-sub-border, rgba(127,127,127,0.26));
				background: rgba(127,127,127,0.06); color: inherit; cursor: pointer;
				font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace;
			}
			.pw-ta-chip:hover { border-color: rgba(37,99,235,0.5); background: rgba(37,99,235,0.10); }
			.pw-ta-chip.is-preset { border-color: rgba(124,58,237,0.36); background: rgba(124,58,237,0.08); font-family: inherit; }
			.pw-ta-lint-box {
				display:none; margin-top:5px; padding:5px 9px; border-radius:6px; font-size:11.5px; line-height:1.45;
				border:1px solid rgba(217,119,6,0.38); background:rgba(245,158,11,0.09);
			}
		</style>
		<script type="text/javascript">
		(function() {
			var AC = ]===] .. cfg_json .. [===[;
			var EXCL_PRESETS = {
				mijia: ["io.mi.com", "dlg.io.mi.com", "api.io.mi.com", "ott.io.mi.com", "miwifi.com", "xiaomi.com"],
				apple: ["courier.push.apple.com", "push.apple.com", "time.apple.com", "captive.apple.com", "mesu.apple.com"],
				stun: ["stun.l.google.com", "stun.qq.com", "stun.miwifi.com", "stun.playstation.net", "stun.valve.net", "xboxlive.com", "srv.nintendo.net"],
				ntp: ["pool.ntp.org", "ntp.aliyun.com", "ntp.tencent.com", "time.windows.com", "time.cloudflare.com"]
			};

			function isBalancedRegex(pat) {
				var stack = [];
				var esc = false;
				for (var i = 0; i < pat.length; i++) {
					var c = pat.charAt(i);
					if (esc) { esc = false; continue; }
					if (c === "\\") { esc = true; continue; }
					if (c === "(" || c === "[") stack.push(c);
					else if (c === ")") { if (stack.pop() !== "(") return false; }
					else if (c === "]") { if (stack.pop() !== "[") return false; }
				}
				return stack.length === 0;
			}

			function isValidIpv4(s) {
				var m = s.match(/^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$/);
				if (!m) return false;
				for (var i = 1; i <= 4; i++) { if (parseInt(m[i], 10) > 255) return false; }
				return true;
			}

			function isValidIpv6Loose(s) {
				return s.indexOf(":") !== -1 && /^[0-9a-fA-F:.]+$/.test(s) && s.indexOf(":::") === -1;
			}

			window.pwLintRuleTextarea = function(ta, isIp) {
				if (!ta) return [];
				var errs = [];
				var lines = String(ta.value || "").split(/\r?\n/);
				for (var i = 0; i < lines.length; i++) {
					var raw = lines[i].trim();
					if (!raw || raw.charAt(0) === "#") continue;
					var body = raw.indexOf("regexp:") === 0 ? raw.replace(/\s+#.*$/, "").trim() : raw.replace(/#.*$/, "").trim();
					if (!body) continue;
					if (isIp) {
						if (/^geoip:[a-zA-Z0-9_!@-]+$/i.test(body)) continue;
						var cm = body.match(/^([^/]+)\/(\d+)$/);
						if (cm) {
							var p = parseInt(cm[2], 10);
							var ok4 = isValidIpv4(cm[1]) && p >= 0 && p <= 32;
							var ok6 = isValidIpv6Loose(cm[1]) && p >= 0 && p <= 128;
							if (!ok4 && !ok6) errs.push({ line: i + 1, msg: AC.err_cidr });
						} else if (!isValidIpv4(body) && !isValidIpv6Loose(body)) {
							errs.push({ line: i + 1, msg: AC.err_cidr });
						}
					} else {
						if (/^[a-zA-Z][a-zA-Z0-9+.-]*:\/\//.test(body) || /[/?]/.test(body.replace(/^regexp:.*$/, ""))) {
							errs.push({ line: i + 1, msg: AC.err_url, fixable: true });
						} else if (/^regexp:/i.test(body)) {
							var rx = body.slice(7).trim();
							if (!rx || !isBalancedRegex(rx)) errs.push({ line: i + 1, msg: AC.err_regex });
						} else if (/^(keyword:|geosite:)/i.test(body)) {
							var rest = body.slice(body.indexOf(":") + 1).trim();
							if (!rest || /\s/.test(rest)) errs.push({ line: i + 1, msg: AC.err_dom });
						} else {
							var dh = body.replace(/^(full:|domain:)/i, "").replace(/^\.+/, "").trim();
							if (!dh || /\s/.test(dh) || !/^[a-zA-Z0-9_.-]+$/.test(dh)) {
								errs.push({ line: i + 1, msg: AC.err_dom });
							}
						}
					}
					if (errs.length >= 4) break;
				}
				return errs;
			};

			window.pwInsertRulePrefix = function(ta, pfx, isSuffixMode) {
				if (!ta) return;
				var val = ta.value || "";
				var start = ta.selectionStart || 0;
				var end = ta.selectionEnd || 0;
				var lineStart = val.lastIndexOf("\n", Math.max(0, start - 1)) + 1;
				var lineEnd = val.indexOf("\n", end);
				if (lineEnd === -1) lineEnd = val.length;
				var chunk = val.slice(lineStart, lineEnd);
				var updated;
				if (!chunk.trim()) {
					updated = pfx;
				} else {
					updated = chunk.split("\n").map(function(ln) {
						var t = ln.trim();
						if (!t || t.charAt(0) === "#") return ln;
						if (isSuffixMode) {
							return t.replace(/\/\d+$/, "") + pfx;
						}
						return pfx + t.replace(/^(full:|domain:|keyword:|regexp:|geosite:)/i, "");
					}).join("\n");
				}
				ta.value = val.slice(0, lineStart) + updated + val.slice(lineEnd);
				ta.focus();
				var curPos = lineStart + updated.length;
				ta.setSelectionRange(curPos, curPos);
				ta.dispatchEvent(new Event("input", { bubbles: true }));
				ta.dispatchEvent(new Event("change", { bubbles: true }));
			};

			window.pwCleanSingleRuleTextarea = function(ta, isIp) {
				if (!ta) return;
				var lines = String(ta.value || "").replace(/\r\n/g, "\n").split("\n");
				var seen = Object.create(null);
				var out = [];
				lines.forEach(function(raw) {
					var t = raw.trim();
					if (!t) return;
					if (t.charAt(0) === "#") { out.push(t); return; }
					var cmt = "";
					var body = t;
					if (!/^regexp:/i.test(t) && !/^[a-zA-Z]+:\/\//.test(t) && t.indexOf("#") !== -1) {
						var idx = t.indexOf("#");
						body = t.slice(0, idx).trim();
						cmt = t.slice(idx).trim();
					}
					if (isIp) {
						body = body.replace(/^\[([^\]]+)\]:\d+$/, "$1");
						if (body.indexOf(":") !== -1 && body.split(":").length === 2 && /^\d+\.\d+\.\d+\.\d+:\d+$/.test(body)) {
							body = body.replace(/:\d+$/, "");
						}
						body = body.toLowerCase();
					} else if (!/^(regexp:|keyword:|geosite:)/i.test(body)) {
						var pfx = "";
						if (/^full:/i.test(body)) { pfx = "full:"; body = body.slice(5).trim(); }
						else if (/^domain:/i.test(body)) { body = body.slice(7).trim(); }
						body = body.replace(/^[a-zA-Z][a-zA-Z0-9+.-]*:\/\//, "").replace(/[/?#].*$/, "").replace(/^[^@]+@/, "").replace(/:\d+$/, "").replace(/^\*\./, "").replace(/^\.+|\.+$/g, "").toLowerCase();
						if (body) body = pfx + body;
					}
					if (!body) return;
					var dk = /^regexp:/i.test(body) ? body : body.toLowerCase();
					if (seen[dk]) return;
					seen[dk] = 1;
					out.push(cmt ? (body + " " + cmt) : body);
				});
				ta.value = out.join("\n");
				ta.dispatchEvent(new Event("input", { bubbles: true }));
				ta.dispatchEvent(new Event("change", { bubbles: true }));
			};

			function appendPresetToTextarea(ta, list) {
				if (!ta || !Array.isArray(list)) return;
				var cur = String(ta.value || "").replace(/\r\n/g, "\n");
				var seen = Object.create(null);
				cur.split("\n").forEach(function(ln) {
					var b = ln.replace(/#.*$/, "").trim().toLowerCase().replace(/^(full:|domain:)/, "");
					if (b) seen[b] = 1;
				});
				var added = [];
				list.forEach(function(d) {
					if (!seen[d.toLowerCase()]) {
						seen[d.toLowerCase()] = 1;
						added.push(d);
					}
				});
				if (!added.length) {
					if (window.pwToast) window.pwToast(AC.already_has, "info");
					return;
				}
				ta.value = (cur.trim() ? (cur.replace(/\n+$/, "") + "\n") : "") + added.join("\n") + "\n";
				ta.dispatchEvent(new Event("input", { bubbles: true }));
				ta.dispatchEvent(new Event("change", { bubbles: true }));
				if (window.pwToast) window.pwToast("✓ " + AC.added_preset + " (+" + added.length + ")", "ok");
			}

			window.pwMountRuleTextareaAssist = function(ta, isIp, presetMode) {
				if (!ta || ta.dataset.pwAssistMounted === "1") return;
				ta.dataset.pwAssistMounted = "1";
				var bar = document.createElement("div");
				bar.className = "pw-ta-assist-bar";
				var items = isIp
					? [
						{ lbl: "+ /32", fn: function() { window.pwInsertRulePrefix(ta, "/32", true); } },
						{ lbl: "+ /24", fn: function() { window.pwInsertRulePrefix(ta, "/24", true); } }
					]
					: [
						{ lbl: "+ full:", fn: function() { window.pwInsertRulePrefix(ta, "full:", false); } },
						{ lbl: "+ domain:", fn: function() { window.pwInsertRulePrefix(ta, "domain:", false); } },
						{ lbl: "+ keyword:", fn: function() { window.pwInsertRulePrefix(ta, "keyword:", false); } },
						{ lbl: "+ regexp:", fn: function() { window.pwInsertRulePrefix(ta, "regexp:", false); } }
					];
				items.forEach(function(it) {
					var b = document.createElement("button");
					b.type = "button";
					b.className = "pw-bare-btn pw-ta-chip";
					b.textContent = it.lbl;
					b.onclick = it.fn;
					bar.appendChild(b);
				});
				var cleanBtn = document.createElement("button");
				cleanBtn.type = "button";
				cleanBtn.className = "pw-bare-btn pw-ta-chip";
				cleanBtn.style.fontFamily = "inherit";
				cleanBtn.textContent = "🧹 " + AC.clean_btn;
				cleanBtn.onclick = function() { window.pwCleanSingleRuleTextarea(ta, isIp); runLint(); };
				bar.appendChild(cleanBtn);

				if (presetMode === "excluded") {
					[
						{ k: "mijia", lbl: "🏠 " + AC.preset_mijia },
						{ k: "apple", lbl: "🍎 " + AC.preset_apple },
						{ k: "stun",  lbl: "🎮 " + AC.preset_stun },
						{ k: "ntp",   lbl: "🕒 " + AC.preset_ntp }
					].forEach(function(pr) {
						var pb = document.createElement("button");
						pb.type = "button";
						pb.className = "pw-bare-btn pw-ta-chip is-preset";
						pb.textContent = pr.lbl;
						pb.onclick = function() { appendPresetToTextarea(ta, EXCL_PRESETS[pr.k]); runLint(); };
						bar.appendChild(pb);
					});
				}

				var lintBox = document.createElement("div");
				lintBox.className = "pw-ta-lint-box";
				ta.parentNode.insertBefore(bar, ta);
				if (ta.nextSibling) ta.parentNode.insertBefore(lintBox, ta.nextSibling);
				else ta.parentNode.appendChild(lintBox);

				var timer = null;
				function runLint() {
					var errs = window.pwLintRuleTextarea(ta, isIp);
					if (!errs.length) {
						lintBox.style.display = "none";
						lintBox.innerHTML = "";
						return;
					}
					var esc = function(s) { return String(s || "").replace(/[&<>"']/g, function(c) { return ({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"})[c]; }); };
					var hasFix = errs.some(function(e) { return e.fixable; });
					lintBox.innerHTML = errs.map(function(e) {
						return "<div>⚠ <b>" + esc(AC.line_lbl) + " " + e.line + ":</b> " + esc(e.msg) + "</div>";
					}).join("") + (hasFix ? '<div style="margin-top:4px;"><button type="button" class="pw-bare-btn pw-ta-chip" style="font-family:inherit;" data-lint-fix="1">✨ ' + esc(AC.fix_now) + '</button></div>' : '');
					var fb = lintBox.querySelector("[data-lint-fix='1']");
					if (fb) fb.onclick = function() { window.pwCleanSingleRuleTextarea(ta, isIp); runLint(); };
					lintBox.style.display = "block";
				}
				ta.addEventListener("input", function() {
					if (timer) clearTimeout(timer);
					timer = setTimeout(runLint, 200);
				});
			};

			document.addEventListener("DOMContentLoaded", function() {
				["direct_host", "direct_ip", "proxy_host", "proxy_ip", "block_host", "block_ip", "domains_excluded"].forEach(function(k) {
					var ta = document.querySelector('textarea[id$=".' + k + '"]');
					if (ta) window.pwMountRuleTextareaAssist(ta, /_ip$/.test(k), k === "domains_excluded" ? "excluded" : "");
				});
			});
		})();
		</script>]===]
	end
end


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
end

return api.return_map(m)
