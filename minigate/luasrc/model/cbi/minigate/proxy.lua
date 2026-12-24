local m, s, o
local uc = require "luci.model.uci".cursor()

-- 保存并应用后由 procd 的配置触发器重新生成并重载反向代理
m = Map("minigate", translate("MiniGate - Reverse Proxy"), translate("Configure proxy rules first. Advanced settings for HTTP redirect, IPv6, LAN resolution and access regions are below. Changes take effect automatically after saving and applying."))

local ddns_domains = {}
local ddns_ok = {}
local wildcard_domains = {}
local normal_domains = {}
local ctl = require "luci.controller.minigate"
uc:foreach("minigate", "ddns", function(sec)
    local d = sec.domain or ""
    if d ~= "" then
        ddns_domains[#ddns_domains + 1] = d
        if (ctl.ddns_state(d).status or "") == "ok" then ddns_ok[d] = true end
        if d:match("^%*%.") then
            wildcard_domains[#wildcard_domains + 1] = d
        else
            normal_domains[#normal_domains + 1] = d
        end
    end
end)

s = m:section(SimpleSection); s.template = "minigate/style"
if #ddns_domains == 0 then
    s = m:section(SimpleSection); s.template = "minigate/proxy_empty"
end

-- 子域名前缀：一段字母、数字或连字符
local function valid_prefix(value)
    value = tostring(value or "")
    return #value >= 1 and #value <= 63 and value:match("^[%w%-]+$") and not value:match("^%-") and not value:match("%-$")
end

-- ================================
-- 通配符域名
-- ================================
if #wildcard_domains > 0 then

s = m:section(TypedSection, "proxy_wildcard", translate("Wildcard domains"),
    translate("Configure the listen port and HTTPS. Forwarding is controlled by subdomain rules. When disabled, all subdomains below it are disabled as well."))
s.anonymous = true
s.addremove = true
s.template = "cbi/tblsection"

o = s:option(Flag, "enabled", translate("Enable"))
o.default = "1"
o.rmempty = false

o = s:option(ListValue, "domain", translate("Domain"))
o:value("", translate("-- Select --"))
for _, d in ipairs(wildcard_domains) do
    local label = d
    if ddns_ok[d] then label = d .. " ✓" end
    o:value(d, label)
end
o.rmempty = false

o = s:option(Value, "listen_port", translate("Listen port"))
o.datatype = "port"
o.default = "2000"
o.rmempty = false

o = s:option(ListValue, "ssl", "HTTPS")
o:value("1", translate("Enabled"))
o:value("0", translate("Disabled"))
o.default = "1"
o.rmempty = false

-- ================================
-- 子域名规则
-- ================================
s = m:section(TypedSection, "subproxy", translate("Subdomain rules"), translate("WebSocket is automatically supported for all sites."))
s.anonymous = true
s.addremove = true
s.sortable = true
s.template = "cbi/tblsection"

o = s:option(Flag, "enabled", translate("Enable"))
o.default = "1"
o.rmempty = false

o = s:option(ListValue, "parent_domain", translate("Parent domain"))
o:value("", "--")
for _, d in ipairs(wildcard_domains) do
    local base = d:gsub("^%*%.", "")
    o:value(base, d)
end
o.rmempty = false

o = s:option(Value, "prefix", translate("Prefix"))
o.rmempty = false
o.placeholder = "app"
o.validate = function(self, value)
    if valid_prefix(value) then return value end
    return nil, translate("Prefix may only contain letters, digits and hyphens, for example app")
end

o = s:option(Value, "target_addr", translate("Target address"))
o.datatype = "host"
o.rmempty = false
o.placeholder = "192.168.1.100"

o = s:option(Value, "target_port", translate("Port"))
o.datatype = "port"
o.default = "80"
o.rmempty = false

o = s:option(DummyValue, "_final", translate("Resolved domain"))
o.rawhtml = true
o.cfgvalue = function(self, section)
    local base = m.uci:get("minigate", section, "parent_domain") or ""
    local prefix = m.uci:get("minigate", section, "prefix") or ""
    if prefix ~= "" and base ~= "" then
        return '<strong class="mgx-ok">' .. (prefix .. "." .. base):gsub("[<>&\"']", "") .. '</strong>'
    end
    return '<span class="mgx-muted">--</span>'
end

end -- wildcard_domains

-- ================================
-- 普通域名代理
-- ================================
if #normal_domains > 0 or #wildcard_domains == 0 then

s = m:section(TypedSection, "proxy", translate("Proxy rules"),
    translate("Reverse proxy for non-wildcard domains. Each port can only serve one protocol (HTTP or HTTPS); conflicting rules do not take effect and are shown on the overview page. WebSocket is automatically supported for all sites."))
s.anonymous = true
s.addremove = true
s.template = "cbi/tblsection"
s.sortable = true

o = s:option(Flag, "enabled", translate("Enable"))
o.default = "1"
o.rmempty = false

o = s:option(ListValue, "domain", translate("Domain"))
o:value("", translate("-- Select --"))
for _, d in ipairs(normal_domains) do
    local label = d
    if ddns_ok[d] then label = d .. " ✓" end
    o:value(d, label)
end
o.rmempty = false

o = s:option(Value, "listen_port", translate("Port"))
o.datatype = "port"
o.default = "443"
o.rmempty = false

o = s:option(Value, "target_addr", translate("Target address"))
o.datatype = "host"
o.rmempty = false
o.placeholder = "192.168.1.100"

o = s:option(Value, "target_port", translate("Target port"))
o.datatype = "port"
o.default = "80"
o.rmempty = false

o = s:option(ListValue, "ssl", "HTTPS")
o:value("1", translate("Enabled"))
o:value("0", translate("Disabled"))
o.default = "1"
o.rmempty = false

end -- normal_domains

s = m:section(NamedSection, "global", "global", translate("Advanced Settings: HTTP Redirect and IPv6"),
    translate("HTTP redirect lets every HTTPS-enabled listen port also accept HTTP. Plaintext requests are redirected with HTTP 308 to HTTPS on the same domain and port."))
s.anonymous = true

o = s:option(Flag, "http_redirect", translate("Enable HTTP redirect"))
o.default = "0"
o.rmempty = false

o = s:option(Flag, "ipv6_listen", translate("Listen on IPv6"))
o.description = translate("When enabled, the reverse proxy listens on both IPv4 and IPv6 addresses (listen [::]:port).")
o.default = "0"
o.rmempty = false

local lan_ip_auto = uc:get("network", "lan", "ipaddr")
if type(lan_ip_auto) == "table" then lan_ip_auto = lan_ip_auto[1] end
lan_ip_auto = lan_ip_auto and lan_ip_auto:match("^(%d+%.%d+%.%d+%.%d+)")

s = m:section(NamedSection, "global", "global", translate("Advanced Settings: LAN Direct Resolution"),
    translate("Let LAN devices resolve the proxied domains on this page directly to this machine's LAN address: traffic bypasses the public IP, hairpin NAT on the main router, upstream DNS caches, and the proxy itself; public DNS resolution is unchanged.") .. " " ..
    translate("Only affects devices using this machine's DNS (dnsmasq), and requires the public port mapping to keep the same port numbers."))
s.anonymous = true

o = s:option(Flag, "lan_dns", translate("Enable LAN direct resolution"))
o.default = "0"
o.rmempty = false

o = s:option(Value, "lan_ip", translate("LAN address to resolve to"), translate("Leave empty to use the LAN interface IPv4 address automatically."))
o.datatype = "ip4addr"
o.placeholder = lan_ip_auto and translatef("Auto (%s)", lan_ip_auto) or translate("Auto")
o:depends("lan_dns", "1")

s = m:section(NamedSection, "global", "global", translate("Advanced Settings: Public Access Regions"),
    translate("When enabled, only public IP addresses from the selected regions may access all reverse-proxied sites of this plugin, including HTTP redirects and WebSocket connections. Other regions and unknown locations are disconnected.") .. " " ..
    translate("LAN private and loopback addresses remain usable, and other services such as SSH and RustDesk are unaffected. Both IPv4 and IPv6 are checked according to the actual connection source.") .. " " ..
    translate("Uses the offline location database bundled with this release. Locations may be inaccurate; access while traveling or through an out-of-province proxy exit may also be denied."))
s.anonymous = true

o = s:option(Flag, "access_enabled", translate("Restrict public access by region"))
o.default = "0"
o.rmempty = false

local REGION_LABELS = {
    ["110000"] = translate("Beijing"), ["120000"] = translate("Tianjin"), ["130000"] = translate("Hebei"), ["140000"] = translate("Shanxi"),
    ["150000"] = translate("Inner Mongolia"), ["210000"] = translate("Liaoning"), ["220000"] = translate("Jilin"), ["230000"] = translate("Heilongjiang"),
    ["310000"] = translate("Shanghai"), ["320000"] = translate("Jiangsu"), ["330000"] = translate("Zhejiang"), ["340000"] = translate("Anhui"),
    ["350000"] = translate("Fujian"), ["360000"] = translate("Jiangxi"), ["370000"] = translate("Shandong"), ["410000"] = translate("Henan"),
    ["420000"] = translate("Hubei"), ["430000"] = translate("Hunan"), ["440000"] = translate("Guangdong"), ["450000"] = translate("Guangxi"),
    ["460000"] = translate("Hainan"), ["500000"] = translate("Chongqing"), ["510000"] = translate("Sichuan"), ["520000"] = translate("Guizhou"),
    ["530000"] = translate("Yunnan"), ["540000"] = translate("Tibet"), ["610000"] = translate("Shaanxi"), ["620000"] = translate("Gansu"),
    ["630000"] = translate("Qinghai"), ["640000"] = translate("Ningxia"), ["650000"] = translate("Xinjiang"), ["710000"] = translate("Taiwan"),
    ["810000"] = translate("Hong Kong SAR"), ["820000"] = translate("Macao SAR")
}

local access_regions = {}
local regions_file = io.open("/usr/lib/minigate/geo/regions.txt", "r")
if regions_file then
    for line in regions_file:lines() do
        local code, name = line:match("^(%d+) (.+)$")
        if code then access_regions[#access_regions + 1] = {code, name} end
    end
    regions_file:close()
end

-- 34 个地区按大区分组，收起时只显示已选地区，展开后可搜索（模板 minigate/region_select）
local REGION_GROUPS = {translate("North China"), translate("Northeast China"), translate("East China"), translate("Central China"), translate("South China"), translate("Southwest China"), translate("Northwest China"), translate("Hong Kong, Macao and Taiwan")}
local function region_group(code)
    local prefix = tonumber(code:sub(1, 2)) or 99
    if prefix < 20 then return 1 elseif prefix < 30 then return 2 elseif prefix < 40 then return 3
    elseif prefix < 44 then return 4 elseif prefix < 50 then return 5 elseif prefix < 60 then return 6
    elseif prefix < 70 then return 7 end
    return 8
end

o = s:option(MultiValue, "access_regions", translate("Allowed provincial regions"), translate("Select one or more regions allowed to access. Disable region restriction to allow all regions again."))
o.widget = "checkbox"
o.template = "minigate/region_select"
o.default = "510000"
o.rmempty = false
o:depends("access_enabled", "1")
o.groups = {}
for i, name in ipairs(REGION_GROUPS) do o.groups[i] = {name, {}} end
-- 旧版本以 list 保存；统一转成以空格分隔的字符串供复选框回显
o.cfgvalue = function(self, section)
    local value = m.uci:get("minigate", section, "access_regions")
    if type(value) == "table" then return table.concat(value, " ") end
    return value
end
local valid_regions = {}
for _, region in ipairs(access_regions) do
    o:value(region[1], REGION_LABELS[region[1]] or region[2])
    valid_regions[region[1]] = true
    local group = o.groups[region_group(region[1])][2]
    group[#group + 1] = region[1]
end
o.validate = function(self, value, section)
    local values = {}
    if type(value) == "table" then
        values = value
    else
        for code in tostring(value or ""):gmatch("%S+") do values[#values + 1] = code end
    end
    if #values == 0 then return nil, translate("Select at least one allowed region") end
    for _, code in ipairs(values) do
        if not valid_regions[code] then return nil, translate("Select valid provincial regions from the list") end
    end
    return table.concat(values, " ")
end
-- 关闭地区限制时这个字段被隐藏、不会提交；LuCI 不在服务端判断依赖，
-- 不跳过会把「未提交」当成未选择而报错，导致整页无法保存。
o.parse = function(self, section, novld)
    if self.map:formvalue("cbid.minigate." .. section .. ".access_enabled") ~= "1" then return end
    return MultiValue.parse(self, section, novld)
end

return m
