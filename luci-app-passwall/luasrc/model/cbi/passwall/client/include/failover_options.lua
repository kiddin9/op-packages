local m, s, data = ...

local api = m.api
local nodes_table = (data and data.nodes_table) or api.get_valid_nodes()

if not m._nodes_dynamiclist_com then
	local cbi = require "luci.cbi"
	local dl_com = cbi.Template(m:template_path("/cbi/nodes_dynamiclist_com"))
	dl_com.map = m
	table.insert(m.children, 1, dl_com)
	m._nodes_dynamiclist_com = true
end

s:tab("Failover", translate("Failover"))

local o

o = s:taboption("Failover", DummyValue, "_failover_status_panel", "")
o.rawhtml = true
o.template = m:template_path("/include/failover")

o = s:taboption("Failover", Flag, "failover_enable", translate("Enable Failover"),
	translate("Automatically monitor the primary node (supports normal nodes and shunt default nodes) and hot-switch to an available backup node upon failure without manual Socks configuration."))
o.default = "0"
o.rmempty = false

o = s:taboption("Failover", ListValue, "failover_mode", translate("Backup Node Source"),
	translate("Choose how candidate backup nodes are selected and ordered when the primary node fails."))
o:depends("failover_enable", true)
o.default = "auto"
o:value("auto", translate("All Available Nodes (Recommended)"))
o:value("manual", translate("Manual Selection & Order"))
o:value("batch", translate("Group & Keyword Rules"))

o = s:taboption("Failover", Flag, "failover_exclude_info", translate("Exclude Info & Quota Nodes"),
	translate("Automatically skip non-proxy informational entries such as remaining traffic, expiration date, website, or maintenance notices."))
o.default = "1"
o.rmempty = false
o:depends({ failover_enable = true, failover_mode = "auto" })

local dl = s:taboption("Failover", DynamicList, "failover_backup_nodes", translate("List of backup nodes"),
	translate("Ordered failover nodes (drag to reorder priority). Automatically used in sequence when the primary node fails health checks."))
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

o = s:taboption("Failover", DummyValue, "_failover_manual_btns", "　")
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

o = s:taboption("Failover", MultiValue, "failover_node_group", translate("Select Group"),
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

o = s:taboption("Failover", Value, "failover_match_rule", translate("Node Matching Rules"))
o:depends({ failover_enable = true, failover_mode = "batch" })
local descrStr = "Example: <code>^A && B && !C && D$</code><br>"
descrStr = descrStr .. "This means the node remark must start with A (^), include B, exclude C (!), and end with D ($).<br>"
descrStr = descrStr .. "Conditions are joined by <code>&&</code> (AND), and their order does not affect the result.<br>"
descrStr = descrStr .. "Multiple groups can be separated by <code>||</code> (OR), matching succeeds if any group matches.<br>"
descrStr = descrStr .. "Example: <code>A && B || C && D</code> means (A AND B) OR (C AND D)."
o.description = translate(descrStr)

o = s:taboption("Failover", Flag, "failover_restore", translate("Auto Switch Back to Primary"),
	translate("Immediately switch back to the main node when it becomes available."))
o.default = "1"
o.rmempty = false
o:depends("failover_enable", true)

o = s:taboption("Failover", Flag, "failover_custom_probe", translate("Custom Health Check Settings"),
	translate("Use built-in balanced probe parameters by default (Gstatic 204 check every 30s, 3s timeout, 1 retry). Enable to customize."))
o.default = "0"
o.rmempty = false
o:depends("failover_enable", true)

o = s:taboption("Failover", Value, "failover_probe_url", translate("Probe URL"),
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

o = s:taboption("Failover", Value, "failover_testing_time", translate("How often to test"), translate("Units:seconds"))
o.datatype = "min(10)"
o.default = "30"
o.placeholder = "30"
o:depends({ failover_enable = true, failover_custom_probe = true })

o = s:taboption("Failover", Value, "failover_connect_timeout", translate("Timeout seconds"), translate("Units:seconds"))
o.datatype = "range(2,10)"
o.default = "3"
o.placeholder = "3"
o:depends({ failover_enable = true, failover_custom_probe = true })

o = s:taboption("Failover", Value, "failover_retry_num", translate("Timeout retry num"))
o.datatype = "range(1,5)"
o.default = "1"
o.placeholder = "1"
o:depends({ failover_enable = true, failover_custom_probe = true })
