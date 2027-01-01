local api = require "luci.kwall.api"
local simple_util = require "luci.kwall.util_simple_shunt"
api.set_default_cbi()

local datatypes = api.datatypes
local http = require "luci.http"

local m = Map()

local from = http.formvalue("from") or ""
if from == "global" then
	m.redirect = api.url("settings")
else
	m.redirect = api.url("simple_shunt") .. "?tab=rules"
end

if not arg[1] then
	http.redirect(m.redirect)
	return m
end

local is_new_shunt_draft = false
if not m:get(arg[1]) then
	if not api.is_ephemeral_draft_id(arg[1], "spl_new_") then
		http.redirect(m.redirect)
		return m
	end
	is_new_shunt_draft = true
	local exist_rmks = {}
	m:foreach("simple_shunt_rule", function(r)
		if r.remarks and r.remarks ~= "" then exist_rmks[r.remarks] = true end
	end)
	local q_rmk = api.trim(http.formvalue("remarks") or "")
	if q_rmk == "" or exist_rmks[q_rmk] then
		local base_t = translate("Custom Rule")
		local idx = 1
		q_rmk = base_t .. " " .. tostring(idx)
		while exist_rmks[q_rmk] do
			idx = idx + 1
			q_rmk = base_t .. " " .. tostring(idx)
		end
	end
	local q_node = api.trim(http.formvalue("node") or "")
	if q_node == "" or q_node:find("[^%w_%-]") then q_node = "_default" end
	local q_before = api.trim(http.formvalue("before") or "")
	api.prepare_ephemeral_cbi_draft(m, arg[1], "simple_shunt_rule", {
		enabled = "1",
		remarks = q_rmk,
		node = q_node,
	}, {
		seed_key = "kwl_seed_" .. arg[1],
		on_materialize = function(real_uci, sid)
			local target_idx = nil
			real_uci:foreach(m.config, "simple_shunt_rule", function(r)
				local sname = r[".name"]
				local ri = tonumber(r[".index"])
				if q_before ~= "" and sname == q_before and sname ~= sid and ri then
					target_idx = ri
					return false
				end
				if sname ~= sid and (sname == "spl_proxy" or sname == "spl_rh_cn") then
					if ri and (not target_idx or ri < target_idx) then
						target_idx = ri
					end
				end
			end)
			if target_idx then
				pcall(function() real_uci:reorder(m.config, sid, target_idx) end)
			end
		end,
	})
end

m:appendTemplate("/cbi/nodes_dynamiclist_com")
m:appendTemplate("/cbi/nodes_listvalue_com")

m.description = (m.description or "") .. "\n" .. [[
	<style>
		div[id^="cbid.kwall."] .cbi-value-field {
			display: flex;
			flex-wrap: wrap;
			gap: 0.8em;
		}
		div[id^="cbid.kwall."] .cbi-checkbox {
			display: inline-flex;
			align-items: center;
		}
	</style>
]]

local function clean_lines(text)
	if not text then return {} end
	local nbsp = string.char(0xC2, 0xA0)
	local fw_space = string.char(0xE3, 0x80, 0x80)
	text = tostring(text)
		:gsub("\t", " ")
		:gsub(nbsp, " ")
		:gsub(fw_space, " ")
		:gsub("\r\n", "\n")
	local lines, seen = {}, {}
	for line in text:gmatch("[^\n]+") do
		line = api.trim(line)
		if line ~= "" and not seen[line] then
			seen[line] = true
			lines[#lines + 1] = line
		end
	end
	return lines
end

local remarks_lookup = {}
m:foreach("simple_shunt_rule", function(r)
	if r[".name"] ~= arg[1] and r.remarks and r.remarks ~= "" then
		remarks_lookup[r.remarks] = r[".name"]
	end
end)

local node_list = api.get_node_list()

local s = m:section(NamedSection, arg[1], "simple_shunt_rule", translate("Simple Shunt Rule"))
s.addremove = false
s.dynamic = false

local o

o = s:option(Flag, "enabled", translate("Enable"))
o.default = "1"
o.rmempty = false

if api.is_singbox_extended() and (api.get_singbox_tags() or ""):find("with_wireguard", 1, true) then
	o = s:option(Flag, "warp_exit", translate("Wrap with Cloudflare WARP Clean Exit"),
		translate("Tunnel this channel's traffic through a zero-config free Cloudflare WARP exit inside your selected proxy node to prevent Google CN-redirect ('送中'), Captchas, and ChatGPT datacenter IP blocks."))
	o.default = "0"
end

local remarks = s:option(Value, "remarks", translate("Remarks"))
remarks.default = arg[1]
remarks.rmempty = false
remarks.validate = function(self, value)
	value = api.trim(value or "")
	if value == "" then
		return nil, translate("Remark cannot be empty.")
	end
	if remarks_lookup[value] then
		return nil, translate("This remark already exists, please change a new remark.")
	end
	return value
end

-- 1. Built-in Rule Sets (searchable & grouped multi-select)
local rs_opt = s:option(DynamicList, "rule_sets", translate("Built-in Rule Sets"),
	translate("Curated geosite / geoip rule sets from MetaCubeX/meta-rules-dat. Select multiple sets to route them all through the same target outbound."))
rs_opt.template = m:template_path("/cbi/nodes_dynamiclist")
rs_opt.group = {}
for _, item in ipairs(simple_util.SIMPLE_RULE_SETS) do
	rs_opt:value(item.key, translate(item.label))
	rs_opt.group[#rs_opt.group + 1] = translate(item.group)
end

-- 2. Custom Rule Sets (URLs / local paths / arbitrary geosite or geoip identifiers)
local custom_rs = s:option(DynamicList, "rule_set_urls", translate("Custom Rule Sets"),
	translate("Enter a full .srs/.json URL, local:/path/to/rule.srs, or an identifier such as geosite/bilibili or geoip/cloudflare. Bare names default to geosite."))
custom_rs.validate = function(self, value, t)
	local arr = type(value) == "table" and value or { value }
	for _, v in ipairs(arr) do
		v = api.trim(v or "")
		if v ~= "" then
			local ok = false
			if v:match("^https?://%S+$") or v:match("^local:/%S+$") or v:match("^/%S+$") then
				ok = true
			elseif v:match("^(geosite[/:])?[%w!@%.%_%-]+$") or v:match("^geoip[/:][%w!@%.%_%-]+$") then
				ok = true
			end
			if not ok then
				return nil, v .. " " .. translate("Not true format, please re-enter!")
			end
		end
	end
	return value
end

local rs_hub_opt = s:option(DummyValue, "_custom_rs_quick_hub", " ")
rs_hub_opt.rawhtml = true
rs_hub_opt.cfgvalue = function()
	return string.format([=[
		<div id="pw_rshub_box" style="display:flex;flex-direction:column;gap:7px;padding:9px 11px;border-radius:8px;border:1px solid var(--pw-sub-border,rgba(127,127,127,0.24));background:var(--pw-sub-surface,rgba(127,127,127,0.045));max-width:720px;">
			<div style="display:flex;flex-wrap:wrap;align-items:center;justify-content:space-between;gap:6px 10px;">
				<span style="font-size:12px;font-weight:700;">📦 %s</span>
				<input type="search" id="pw_rshub_search" class="cbi-input-text" style="width:210px !important;max-width:100%%;height:28px !important;min-height:28px !important;margin:0 !important;padding:0 8px !important;font-size:12px;" placeholder="🔍 %s" oninput="window.pwFilterRsQuickHub(this.value)" />
			</div>
			<div id="pw_rshub_pills" style="display:flex;flex-wrap:wrap;gap:5px;"></div>
		</div>
		<script type="text/javascript">//<![CDATA[
		(function() {
			var CATALOG = [
				{ id: "geosite/openai", desc: "OpenAI / ChatGPT" },
				{ id: "geosite/anthropic", desc: "Claude / Anthropic" },
				{ id: "geosite/google-gemini", desc: "Google Gemini" },
				{ id: "geosite/perplexity", desc: "Perplexity AI" },
				{ id: "geosite/netflix", desc: "Netflix" },
				{ id: "geosite/youtube", desc: "YouTube" },
				{ id: "geosite/disney", desc: "Disney+" },
				{ id: "geosite/tiktok", desc: "TikTok" },
				{ id: "geosite/spotify", desc: "Spotify" },
				{ id: "geosite/bahamut", desc: "Bahamut" },
				{ id: "geosite/telegram", desc: "Telegram" },
				{ id: "geosite/twitter", desc: "X / Twitter" },
				{ id: "geosite/github", desc: "GitHub" },
				{ id: "geosite/docker", desc: "Docker Hub" },
				{ id: "geosite/steam", desc: "Steam" },
				{ id: "geosite/epicgames", desc: "Epic Games" },
				{ id: "geosite/bilibili", desc: "Bilibili" },
				{ id: "geosite/apple", desc: "Apple" },
				{ id: "geosite/microsoft", desc: "Microsoft" },
				{ id: "geosite/cloudflare", desc: "Cloudflare" },
				{ id: "geosite/category-ads-all", desc: "Ads Block" },
				{ id: "geoip/telegram", desc: "Telegram IP" },
				{ id: "geoip/netflix", desc: "Netflix IP" },
				{ id: "geoip/google", desc: "Google IP" },
				{ id: "geoip/cloudflare", desc: "Cloudflare IP" },
				{ id: "geoip/cn", desc: "Mainland CN IP" },
				{ id: "geoip/private", desc: "LAN Private IP" }
			];
			function readExistingRuleSetUrls() {
				var set = {};
				var root = document.querySelector('[id^="cbi-kwall-"][id$="-rule_set_urls"]');
				if (!root) return set;
				root.querySelectorAll('input[type="hidden"], input[type="text"], li[data-value]').forEach(function(el) {
					var v = (el.getAttribute("data-value") || el.value || "").trim().toLowerCase();
					if (v) set[v] = true;
				});
				return set;
			}
			window.pwAddRsQuickHubItem = function(ident) {
				var root = document.querySelector('[id^="cbi-kwall-"][id$="-rule_set_urls"]');
				if (!root || !ident) return;
				var exist = readExistingRuleSetUrls();
				if (exist[ident.toLowerCase()]) {
					if (window.pwToast) window.pwToast("✓ " + ident, "ok");
					return;
				}
				var txtInp = root.querySelector('input[type="text"]');
				var addBtn = root.querySelector('.cbi-button-add, button.add, input.cbi-input-add');
				if (txtInp && addBtn) {
					txtInp.value = ident;
					txtInp.dispatchEvent(new Event("input", { bubbles: true }));
					txtInp.dispatchEvent(new Event("change", { bubbles: true }));
					addBtn.click();
					setTimeout(function() { window.pwFilterRsQuickHub(document.getElementById("pw_rshub_search")?.value || ""); }, 40);
					if (window.pwToast) window.pwToast("+ " + ident, "ok");
					return;
				}
				var hiddenProto = root.querySelector('input[name^="cbid.kwall."]');
				if (hiddenProto) {
					var clone = document.createElement("input");
					clone.type = "text";
					clone.className = "cbi-input-text";
					clone.name = hiddenProto.name;
					clone.value = ident;
					clone.style.marginTop = "4px";
					hiddenProto.parentNode.insertBefore(clone, hiddenProto);
					window.pwFilterRsQuickHub(document.getElementById("pw_rshub_search")?.value || "");
				}
			};
			window.pwFilterRsQuickHub = function(q) {
				var wrap = document.getElementById("pw_rshub_pills");
				if (!wrap) return;
				var kw = String(q || "").trim().toLowerCase();
				var exist = readExistingRuleSetUrls();
				var html = "";
				CATALOG.forEach(function(it) {
					if (kw && it.id.toLowerCase().indexOf(kw) === -1 && it.desc.toLowerCase().indexOf(kw) === -1) return;
					var on = !!exist[it.id.toLowerCase()];
					var cls = on ? "pw-pill-green" : (it.id.indexOf("geoip/") === 0 ? "pw-pill-blue" : "pw-pill-slate");
					html += '<button type="button" class="pw-bare-btn pw-pill ' + cls + '" style="font-size:11.5px;cursor:pointer;" title="' + it.desc + '" onclick="window.pwAddRsQuickHubItem(\'' + it.id + '\')">'
						+ (on ? "✓ " : "+ ") + it.id + ' <span style="opacity:0.7;">(' + it.desc + ')</span></button>';
				});
				wrap.innerHTML = html || '<span style="font-size:11.5px;opacity:0.7;">-</span>';
			};
			document.addEventListener("DOMContentLoaded", function() { window.pwFilterRsQuickHub(""); });
			setTimeout(function() { window.pwFilterRsQuickHub(""); }, 80);
		})();
		//]]></script>
	]=],
	translate("Quick-Pick Standard geosite / geoip Identifiers"),
	translate("Filter e.g. openai, steam, telegram..."))
end

-- 3. Custom Domains (bulk multi-line textarea backed by clean UCI list)
local dom_opt = s:option(TextValue, "domains", translate("Custom Domains"))
dom_opt.rows = 6
dom_opt.wrap = "off"
dom_opt.description = "<ul>"
	.. "<li>" .. translate("One domain per line; matches both the root domain and all subdomains automatically (e.g. example.com).") .. "</li>"
	.. "<li>" .. translate("Optional prefixes: 'full:' (exact match), 'keyword:' (substring match), 'regexp:' (regular expression), '#' (comment).") .. "</li>"
	.. "<li>" .. translate("Also supports 'geosite:name' and 'rule-set:remote:https://...' / 'rule-set:local:/path'.") .. "</li>"
	.. "</ul>"
dom_opt.cfgvalue = function(self, section)
	local v = m:get(section, self.option)
	if type(v) == "table" then
		return table.concat(v, "\n")
	end
	return v or ""
end
local function clean_domain_lines(val)
	local out, seen = {}, {}
	for _, raw in ipairs(clean_lines(val)) do
		local norm = (api.canonicalize_quick_rule_line and select(1, api.canonicalize_quick_rule_line(raw, "domain"))) or raw
		local line = (norm:sub(1, 1) == "#") and norm or api.sanitize_domain_entry(norm)
		if line ~= "" then
			if line:sub(1, 1) == "#" then
				out[#out + 1] = line
			elseif not seen[line] then
				seen[line] = true
				out[#out + 1] = line
			end
		end
	end
	return out
end

dom_opt.validate = function(self, value)
	for _, line in ipairs(clean_domain_lines(value)) do
		if line:sub(1, 1) ~= "#" then
			local check_d = line
			local need_host_check = true
			if line:find("regexp:", 1, true) == 1 or line:find("keyword:", 1, true) == 1 then
				need_host_check = false
			elseif line:find("^geosite[/:][%w!@%.%_%-]+$") then
				need_host_check = false
			elseif line:find("rule-set:", 1, true) == 1 or line:find("rs:", 1, true) == 1 then
				local rest = line:sub((line:find(":", 1, true) or 0) + 1)
				if (rest:find("remote:https?://") == 1 or rest:find("local:/%S+$") == 1) and not line:find("%s") then
					need_host_check = false
				else
					return nil, line .. " " .. translate("Not valid domain name, please re-enter!")
				end
			elseif line:find("full:", 1, true) == 1 then
				check_d = api.trim(line:sub(6))
			elseif line:find("domain:", 1, true) == 1 then
				check_d = api.trim(line:sub(8)):gsub("^%.+", "")
			else
				check_d = api.get_std_domain(line)
			end
			if need_host_check and (check_d == "" or not datatypes.hostname(check_d)) then
				return nil, line .. " " .. translate("Not valid domain name, please re-enter!")
			end
		end
	end
	return value
end
dom_opt.write = function(self, section, value)
	local lines = clean_domain_lines(value)
	if #lines == 0 then
		return m:del(section, self.option)
	end
	return m:set(section, self.option, lines)
end

-- 4. Custom IP / CIDR (bulk multi-line textarea backed by clean UCI list)
local ip_opt = s:option(TextValue, "ip_cidrs", translate("Custom IP / CIDR"))
ip_opt.rows = 6
ip_opt.wrap = "off"
ip_opt.description = "<ul>"
	.. "<li>" .. translate("One IPv4 / IPv6 address or CIDR block per line (e.g. 1.1.1.1 or 149.154.160.0/20). '#' for comments.") .. "</li>"
	.. "<li>" .. translate("Also supports 'geoip:code' and 'rule-set:remote:https://...' / 'rule-set:local:/path'.") .. "</li>"
	.. "</ul>"
ip_opt.cfgvalue = function(self, section)
	local v = m:get(section, self.option)
	if type(v) == "table" then
		return table.concat(v, "\n")
	end
	return v or ""
end
ip_opt.validate = function(self, value)
	for _, line in ipairs(clean_lines(value)) do
		if line:sub(1, 1) ~= "#" then
			if line:find("^geoip[/:][%w!@%.%_%-]+$") then
				-- valid geoip shorthand
			elseif line:find("rule-set:", 1, true) == 1 or line:find("rs:", 1, true) == 1 then
				local rest = line:sub((line:find(":", 1, true) or 0) + 1)
				if not ((rest:find("remote:https?://") == 1 or rest:find("local:/%S+$") == 1) and not line:find("%s")) then
					return nil, line .. " " .. translate("Not valid IP format, please re-enter!")
				end
			elseif not (datatypes.ipmask4(line) or datatypes.ipmask6(line)) then
				return nil, line .. " " .. translate("Not valid IP format, please re-enter!")
			end
		end
	end
	return value
end
ip_opt.write = function(self, section, value)
	local lines = clean_lines(value)
	if #lines == 0 then
		return m:del(section, self.option)
	end
	return m:set(section, self.option, lines)
end

-- 5. Target Node & Ordered Failover
local is_rh_rule = api.is_returnhome_mode()
local r_node = s:option(ListValue, "node", translate("Node"),
	translate("Primary target outbound for traffic matching any condition above (OR logic)."))
r_node.template = m:template_path("/cbi/nodes_listvalue")
r_node.group = {}
local function add_builtin_rnode(k, lbl, grp)
	r_node:value(k, lbl)
	r_node.group[#r_node.group + 1] = grp or ""
end
add_builtin_rnode("", translate("Close (Not use)"), "")
add_builtin_rnode("_default", translate("Use default outbound node"), "")
if not is_rh_rule then
	local dyn_grp_lbl = translate("Dynamic Auto-Optimal Pools")
	add_builtin_rnode("_ai_sticky", translate("AI Clean Sticky (Auto Non-HK / Anti-Ban)"), dyn_grp_lbl)
	for _, dt in ipairs(api.DYNAMIC_SHUNT_TARGETS or {}) do
		add_builtin_rnode(dt.key, translate(dt.label), dyn_grp_lbl)
	end
end
add_builtin_rnode("_direct", translate("Direct Connection"), "")
add_builtin_rnode("_blackhole", translate("Blackhole (Block)"), "")
r_node.default = "_default"
r_node.rmempty = false

if not is_rh_rule then
	local r_kw = s:option(Value, "auto_keyword", translate("Dynamic Match Keywords"),
		translate("Match subscription nodes whose remarks contain any keyword (use '|' to separate multiple keywords, e.g. IEPL|专线|家宽). Automatically updates when subscriptions refresh."))
	r_kw.placeholder = "IEPL|专线|新加坡"
	r_kw.pw_validate_empty = true
	r_kw:depends("node", "_auto_keyword")
	api.preserve_when_hidden(r_kw, "node", "_auto_keyword")
	r_kw.validate = function(self, value, section)
		local kw = api.trim(tostring(value or ""))
		if (r_node:formvalue(section) or "") == "_auto_keyword" and kw == "" then
			return nil, translate("Dynamic Match Keywords cannot be empty when Custom Keyword Auto-Pool is selected.")
		end
		return kw
	end
end

local r_fb = s:option(DynamicList, "fallback_nodes", translate("Fallback Nodes"),
	translate("Ordered failover nodes (drag to reorder priority). Automatically used in sequence when the primary node fails health checks."))
r_fb.template = m:template_path("/cbi/nodes_dynamiclist")
r_fb.group = {}
r_fb.rmempty = true
r_fb.cfgvalue = function(self, section)
	local val = m:get(section, self.option)
	if type(val) == "string" then
		return api.split(val, " ")
	end
	return val
end
r_fb.write = function(self, section, value)
	local primary = r_node:formvalue(section) or m:get(section, "node")
	local arr = type(value) == "table" and value or { value }
	local clean, seen = {}, {}
	for _, x in ipairs(arr) do
		if x and x ~= "" and x ~= primary and not seen[x] then
			seen[x] = true
			clean[#clean + 1] = x
		end
	end
	if #clean == 0 then
		return self:remove(section)
	end
	return DynamicList.write(self, section, clean)
end

local r_pre = s:option(ListValue, "proxy_tag", translate("Preproxy"),
	translate("Optional pre-proxy node used to dial the primary node of this rule."))
r_pre.template = m:template_path("/cbi/nodes_listvalue")
r_pre.group = { "" }
r_pre:value("", translate("Close (Not use)"))
local orig_r_pre_write = r_pre.write
r_pre.write = function(self, section, value)
	local primary = r_node:formvalue(section) or m:get(section, "node")
	if not value or value == "" or value == primary or primary == "_direct" or primary == "_blackhole" or primary == "" then
		return self:remove(section)
	end
	return orig_r_pre_write(self, section, value)
end

for _, k1 in ipairs({ "normal_list", "urltest_list", "socks_list", "iface_list" }) do
	for _, v in ipairs(node_list[k1] or {}) do
		r_node:value(v.id, v.remark)
		r_node.group[#r_node.group + 1] = (v.group and v.group ~= "") and v.group or translate("default")
		if k1 ~= "iface_list" then
			r_fb:value(v.id, v.remark)
			r_fb.group[#r_fb.group + 1] = (v.group and v.group ~= "") and v.group or translate("default")
		end
		r_pre:value(v.id, v.remark)
		r_pre.group[#r_pre.group + 1] = (v.group and v.group ~= "") and v.group or translate("default")
	end
end

-- 6. Optional LAN Source Devices / Addresses (Single-instance per-device routing)
local lan_devs = api.get_lan_devices()
local src_opt = s:option(DynamicList, "sources", translate("Source Devices / Addresses"),
	translate("Optional LAN source MAC addresses or device hostnames (Sing-Box) or source IP/CIDR for single-instance per-device routing without extra ACL processes. Leave empty to match all devices."))
for _, dev in ipairs(lan_devs) do
	src_opt:value(dev.mac, dev.label)
end
src_opt.validate = function(self, value)
	local arr = type(value) == "table" and value or { value }
	for _, v in ipairs(arr) do
		v = api.trim(v or "")
		if v ~= "" then
			local ok = datatypes.macaddr(v)
				or datatypes.ip4addr(v) or datatypes.ipmask4(v)
				or datatypes.ip6addr(v) or datatypes.ipmask6(v)
				or datatypes.hostname(v)
				or v == "geoip:private" or v == "geoip/private"
			if not ok then
				return nil, v .. " " .. translate("Not true format, please re-enter!")
			end
		end
	end
	return value
end

-- 7. Optional Inbound / Protocol / Network / Port / Invert Filters
local inb = s:option(MultiValue, "inbound", translate("Inbound Tag"),
	translate("Optional inbound filter. Leave unchecked to match both transparent proxy and local Socks traffic."))
inb:value("tproxy", translate("Transparent proxy"))
inb:value("socks", "Socks")
inb.widget = "checkbox"

local proto = s:option(MultiValue, "protocol", translate("Protocol"))
proto:value("http")
proto:value("tls")
proto:value("quic")
proto:value("bittorrent")
proto.widget = "checkbox"

local net = s:option(ListValue, "network", translate("Network"))
net:value("tcp,udp", "TCP UDP")
net:value("tcp", "TCP")
net:value("udp", "UDP")
net.default = "tcp,udp"

o = s:option(Value, "port", translate("Port"),
	translate("Optional target ports or ranges separated by commas, e.g. 80,443,1000:2000."))
o.validate = function(self, value)
	local v = api.normalize_net_token(value or "", "ports")
	if v == "" then
		return ""
	end
	for part in v:gmatch("[^,]+") do
		local p1, p2 = part:match("^(%d+):(%d+)$")
		if p1 and p2 then
			local n1, n2 = tonumber(p1), tonumber(p2)
			if not (n1 and n2 and n1 >= 1 and n2 <= 65535 and n1 <= n2) then
				return nil, translate("Invalid port or port range (e.g. 80,443,1000:2000)")
			end
		elseif part:match("^%d+$") then
			local n = tonumber(part)
			if not (n and n >= 1 and n <= 65535) then
				return nil, translate("Invalid port or port range (e.g. 80,443,1000:2000)")
			end
		else
			return nil, translate("Invalid port or port range (e.g. 80,443,1000:2000)")
		end
	end
	return v
end

o = s:option(Flag, "invert", translate("Invert"),
	translate("Match traffic NOT hitting the conditions above (Sing-Box only)."))

if is_new_shunt_draft then
	local orig_rmk_validate = remarks.validate
	remarks.validate = function(self, value, section)
		local v, err = orig_rmk_validate(self, value, section)
		if not v then return nil, err end
		local function has_any_val(fv)
			if type(fv) == "table" then
				for _, x in ipairs(fv) do
					if api.trim(tostring(x or "")) ~= "" then return true end
				end
				return false
			end
			for ln in tostring(fv or ""):gmatch("[^\r\n]+") do
				local t = api.trim(ln)
				if t ~= "" and t:sub(1, 1) ~= "#" then return true end
			end
			return false
		end
		local has_cond = has_any_val(rs_opt:formvalue(section))
			or has_any_val(custom_rs:formvalue(section))
			or has_any_val(dom_opt:formvalue(section))
			or has_any_val(ip_opt:formvalue(section))
			or has_any_val(src_opt:formvalue(section))
			or has_any_val(inb:formvalue(section))
			or has_any_val(proto:formvalue(section))
			or has_any_val(s.fields.port and s.fields.port:formvalue(section))
		if not has_cond then
			return nil, translate("Please configure at least one matching condition (rule sets, domains, IP/CIDR, source devices, inbound, protocol, or port).")
		end
		return v
	end
end

do
	local ux = s:option(DummyValue, "_pw_shunt_rule_cfg_ux", "")
	ux.template = m:template_path("/cbi/fullwidth_html")
	ux.rawhtml = true
	ux.cfgvalue = function()
		local cfg_j = (api.jsonc.stringify({
			sec = arg[1],
			req_tip = translate("Required field"),
		}) or "{}"):gsub("</", "<\\/")
		return [[<script type="text/javascript">(function(){
			var C = ]] .. cfg_j .. [[;
			function row(opt) { return document.getElementById("cbi-kwall-" + C.sec + "-" + opt); }
			function readNode() {
				var r = row("node");
				if (!r) return "";
				var hid = r.querySelector('input[type="hidden"][name="cbid.kwall.' + C.sec + '.node"]');
				if (hid) return String(hid.value || "");
				var s = r.querySelector("select");
				return s ? String(s.value || "") : "";
			}
			function star(opt, on) { var r = row(opt); var t = r && r.querySelector(".cbi-value-title"); if (t && window.pwSetReqStar) window.pwSetReqStar(t, on, C.req_tip); }
			function syncStars() {
				star("remarks", true);
				star("node", true);
				star("auto_keyword", readNode() === "_auto_keyword");
			}
			function init() {
				syncStars();
				var f = document.querySelector("form");
				if (f && f.getAttribute("data-pw-spl-vld") !== "1") {
					f.setAttribute("data-pw-spl-vld", "1");
					f.addEventListener("change", function() { setTimeout(syncStars, 20); }, true);
					f.addEventListener("click", function() { setTimeout(syncStars, 30); }, true);
				}
			}
			if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", function() { setTimeout(init, 50); });
			else setTimeout(init, 50);
		})();</script>]]
	end
end

return api.return_map(m)
