local m, s, data = ...

local api = m.api
local nodes_table = (data and data.nodes_table) or api.get_valid_nodes()
local use_tab = not (data and data.no_tab)

if not m._nodes_dynamiclist_com then
	local cbi = require "luci.cbi"
	local dl_com = cbi.Template(m:template_path("/cbi/nodes_dynamiclist_com"))
	dl_com.map = m
	table.insert(m.children, 1, dl_com)
	m._nodes_dynamiclist_com = true
end

if use_tab then
	s:tab("Failover", translate("Smart Optimal"))
end

local function add_opt(...)
	if use_tab then
		return s:taboption("Failover", ...)
	end
	return s:option(...)
end

local function add_divider(key, title, desc, is_first)
	local d = add_opt(DummyValue, key, "")
	d.template = m:template_path("/cbi/section_divider")
	d.divider_title = title
	d.divider_desc = desc or ""
	d.is_first = is_first
	return d
end

local o

o = add_opt(DummyValue, "_failover_status_panel", "")
o.rawhtml = true
o.template = m:template_path("/include/failover")

add_divider("_div_smart_pool", translate("Strategy & Candidate Pool"), translate("Unify latency-based optimal node selection and primary-backup automatic disaster recovery"), true)

o = add_opt(Flag, "failover_enable", translate("Enable Smart Optimal"),
	translate("Host outbound switching on a local managed port (supports global proxy and Simple Shunt default outbound) for zero-reload node optimization and instant outage recovery."))
o.default = "0"
o.rmempty = false

o = add_opt(ListValue, "failover_strategy", translate("Scheduling Strategy"),
	translate("Latency Optimal periodically picks and dwells on faster nodes with anti-flap hysteresis while immediately recovering on failure; Primary-Backup stays pinned to your chosen primary node unless it drops."))
o:depends("failover_enable", true)
o.default = "optimal"
o:value("optimal", translate("Latency Optimal + Auto Failover (Recommended)"))
o:value("failover", translate("Primary-Backup Failover (Primary Node First)"))

o = add_opt(ListValue, "failover_mode", translate("Candidate Node Scope"),
	translate("Define which proxy nodes participate in optimal probing and failover takeover."))
o:depends("failover_enable", true)
o.default = "auto"
o:value("auto", translate("All Available Nodes"))
o:value("batch", translate("Group & Keyword Rules"))
o:value("manual", translate("Manual Selection & Order"))

o = add_opt(Flag, "failover_exclude_info", translate("Exclude Info & Quota Nodes"),
	translate("Automatically skip non-proxy informational entries such as remaining traffic, expiration date, website, or maintenance notices."))
o.default = "1"
o.rmempty = false
o:depends({ failover_enable = true, failover_mode = "auto" })
o:depends({ failover_enable = true, failover_mode = "batch" })

o = add_opt(Flag, "failover_exclude_mult", translate("Exclude High-Multiplier Nodes"),
	translate("Automatically skip nodes marked with 2x, 3x, or high-multiplier tags so background probing and switching never burn premium quota."))
o.default = "1"
o.rmempty = false
o:depends({ failover_enable = true, failover_mode = "auto" })
o:depends({ failover_enable = true, failover_mode = "batch" })

local dl = add_opt(DynamicList, "failover_backup_nodes", translate("Candidate Node List"),
	translate("Drag to adjust priority order. In Primary-Backup mode, nodes are tried in sequence; in Latency Optimal mode, optimal probing runs within this list."))
dl:depends({ failover_enable = true, failover_mode = "manual" })
dl.template = m:template_path("/cbi/nodes_dynamiclist")
dl.group = {}
dl.write = function(self, section, value)
	local v = type(value) == "table" and value or { value }
	local t, seen = {}, {}
	for _, x in ipairs(v) do
		if x and x ~= "" and not seen[x] then
			seen[x] = true
			t[#t + 1] = x
		end
	end
	return DynamicList.write(self, section, t)
end
for _, v in ipairs(nodes_table) do
	if v.node_type == "normal" then
		dl:value(v.id, v.remark)
		dl.group[#dl.group + 1] = (v.group and v.group ~= "") and v.group or translate("default")
	end
end

o = add_opt(DummyValue, "_failover_manual_btns", "　")
o.rawhtml = true
o:depends({ failover_enable = true, failover_mode = "manual" })
o.cfgvalue = function(self, section)
	local dl_cbid = dl:cbid(section)
	return string.format([[
		<div class="pw-fo-key-btns" data-dl-cbid="%s">
			<input class="btn cbi-button cbi-button-add" type="button" onclick="window.pwFailoverBatchKey &amp;&amp; window.pwFailoverBatchKey('%s', 'add')" value="%s" />
			<input class="btn cbi-button cbi-button-remove" type="button" onclick="window.pwFailoverBatchKey &amp;&amp; window.pwFailoverBatchKey('%s', 'remove')" value="%s" />
			<input class="btn cbi-button cbi-button-reset" type="button" onclick="window.pwFailoverBatchKey &amp;&amp; window.pwFailoverBatchKey('%s', 'clear')" value="%s" />
		</div>
	]],
	dl_cbid,
	dl_cbid, translate("Add by Keyword"),
	dl_cbid, translate("Remove by Keyword"),
	dl_cbid, translate("Clear List"))
end

o = add_opt(MultiValue, "failover_node_group", translate("Select Group"),
	translate("Leave all unchecked to match across all groups."))
o:depends({ failover_enable = true, failover_mode = "batch" })
o.widget = "checkbox"
o:value("default", translate("default"))
local groups = {}
m:foreach("nodes", function(n)
	if n.group and n.group ~= "" then
		groups[n.group] = true
	end
end)
for k, _ in pairs(groups) do
	o:value(api.UrlEncode(k), k)
end

o = add_opt(Value, "failover_match_rule", translate("Node Matching Rules"))
o:depends({ failover_enable = true, failover_mode = "batch" })
local descrStr = "Example: <code>^A && B && !C && D$</code><br>"
descrStr = descrStr .. "This means the node remark must start with A (^), include B, exclude C (!), and end with D ($).<br>"
descrStr = descrStr .. "Conditions are joined by <code>&&</code> (AND), and their order does not affect the result.<br>"
descrStr = descrStr .. "Multiple groups can be separated by <code>||</code> (OR), matching succeeds if any group matches.<br>"
descrStr = descrStr .. "Example: <code>A && B || C && D</code> means (A AND B) OR (C AND D)."
o.description = translate(descrStr)

local div_probe = add_divider("_div_smart_probe", translate("Anti-Flap Thresholds & Health Probe"), translate("Prevent exit IP oscillation while keeping outage self-healing responsive"), false)
div_probe:depends("failover_enable", true)

o = add_opt(Value, "failover_opt_interval", translate("Optimal Scan Interval"),
	translate("Units:seconds") .. " · " .. translate("How often to run two-stage latency funnel evaluation when the current node is online (outages are still detected every health-check cycle)."))
o.datatype = "min(60)"
o.default = "600"
o.placeholder = "600"
o:value("300", translate("5 Minutes"))
o:value("600", translate("10 Minutes (Recommended)"))
o:value("1800", translate("30 Minutes"))
o:value("3600", translate("60 Minutes"))
o:depends({ failover_enable = true, failover_strategy = "optimal" })

o = add_opt(Value, "failover_comfort_rtt", translate("Comfort Latency Ceiling"),
	translate("Units:ms. As long as the active node stays at or below this HTTP 204 latency (or active high-bandwidth traffic is running), routine background probing and switching stay silent."))
o.datatype = "range(40,500)"
o.default = "130"
o.placeholder = "130"
o:value("80", translate("80 ms (Aggressive)"))
o:value("130", translate("130 ms (Balanced Recommended)"))
o:value("200", translate("200 ms (Conservative Stable)"))
o:depends({ failover_enable = true, failover_strategy = "optimal" })

o = add_opt(Value, "failover_min_diff", translate("Anti-Flap Latency Margin"),
	translate("Units:ms. Above the comfort ceiling, a challenger must pass dual-sample verification and beat the active node by at least 35% and this margin across 2 consecutive scans before switching."))
o.datatype = "range(20,400)"
o.default = "60"
o.placeholder = "60"
o:depends({ failover_enable = true, failover_strategy = "optimal" })

o = add_opt(Flag, "failover_restore", translate("Auto Switch Back to Primary"),
	translate("Immediately switch back to the main node when it becomes available."))
o.default = "1"
o.rmempty = false
o:depends({ failover_enable = true, failover_strategy = "failover" })

o = add_opt(Flag, "failover_custom_probe", translate("Custom Health Check Settings"),
	translate("Use built-in balanced probe parameters by default (Gstatic 204 check every 30s, 3s timeout, 1 retry). Enable to customize."))
o.default = "0"
o.rmempty = false
o:depends("failover_enable", true)

o = add_opt(Value, "failover_probe_url", translate("Probe URL"),
	translate("The URL used to detect the connection status."))
o:value("https://cp.cloudflare.com/", "Cloudflare")
o:value("https://www.gstatic.com/generate_204", "Gstatic")
o:value("https://www.google.com/generate_204", "Google")
o:value("https://www.youtube.com/generate_204", "YouTube")
o:value("https://connect.rom.miui.com/generate_204", "MIUI (CN)")
o:value("https://connectivitycheck.platform.hicloud.com/generate_204", "HiCloud (CN)")
o:value("https://wifi.vivo.com.cn/generate_204", "VIVO (CN)")
o.default = "https://www.gstatic.com/generate_204"
o:depends({ failover_enable = true, failover_custom_probe = true })

o = add_opt(Value, "failover_testing_time", translate("How often to test"), translate("Units:seconds"))
o.datatype = "min(10)"
o.default = "30"
o.placeholder = "30"
o:depends({ failover_enable = true, failover_custom_probe = true })

o = add_opt(Value, "failover_connect_timeout", translate("Timeout seconds"), translate("Units:seconds"))
o.datatype = "range(2,10)"
o.default = "3"
o.placeholder = "3"
o:depends({ failover_enable = true, failover_custom_probe = true })

o = add_opt(Value, "failover_retry_num", translate("Timeout retry num"))
o.datatype = "range(1,5)"
o.default = "1"
o.placeholder = "1"
o:depends({ failover_enable = true, failover_custom_probe = true })
