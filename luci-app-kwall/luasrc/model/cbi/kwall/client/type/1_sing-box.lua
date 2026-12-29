local api = api or require "luci.kwall.api"
local singbox_bin = api.finded_com("sing-box")

if not singbox_bin then
	return
end

-- [[ sing-box ]]
local m, s1 = ...
local type_name = "sing-box"

s1.fields["type"]:value(type_name, "Sing-Box")
if not s1.fields["type"].default then
	s1.fields["type"].default = type_name
end

if s1.val["type"] ~= type_name then
	return
end

local s = NamedSection(m, arg[1], "tmp_" .. s1.sectiontype)
s.parent = s1
s.type_name = type_name
s.option_prefix = "singbox_"
api.set_type_cbi(s)

local ss_method_new_list = {
	"none", "aes-128-gcm", "aes-192-gcm", "aes-256-gcm", "chacha20-ietf-poly1305", "xchacha20-ietf-poly1305", "2022-blake3-aes-128-gcm", "2022-blake3-aes-256-gcm", "2022-blake3-chacha20-poly1305"
}

local ss_method_old_list = {
	"aes-128-ctr", "aes-192-ctr", "aes-256-ctr", "aes-128-cfb", "aes-192-cfb", "aes-256-cfb", "rc4-md5", "chacha20-ietf", "xchacha20",
}

local security_list = { "none", "auto", "aes-128-gcm", "chacha20-poly1305", "zero" }
local header_type_list = { "none", "srtp", "utp", "wechat-video", "dtls", "wireguard" }

local singbox_tags = api.get_singbox_tags()

local sb_ver_ok, singbox_version = api.check_singbox_version()
local version_ge_1_15_0 = sb_ver_ok and api.compare_versions(singbox_version, ">=", "1.15.0") or false
local is_sb_extended = api.is_singbox_extended(singbox_version)
if not sb_ver_ok then
	s1.description = api.get_singbox_version_alert_html()
end

o = s:option(ListValue, "protocol", translate("Protocol"))
o:value("socks", "Socks")
o:value("http", "HTTP")
o:value("shadowsocks", "Shadowsocks")
o:value("vmess", "Vmess")
o:value("trojan", "Trojan")
if singbox_tags:find("with_wireguard") then
	o:value("wireguard", is_sb_extended and "WireGuard / AmneziaWG" or "WireGuard")
	if is_sb_extended then
		o:value("warp", "Cloudflare WARP")
	end
end
local is_legacy_hy1 = (s1.val and s1.val["protocol"] == "hysteria")
if singbox_tags:find("with_quic") and is_legacy_hy1 then
	o:value("hysteria", "Hysteria (v1 Legacy)")
end
o:value("vless", "VLESS")
if singbox_tags:find("with_quic") then
	o:value("tuic", "TUIC")
end
if singbox_tags:find("with_quic") then
	o:value("hysteria2", "Hysteria2")
end
local has_mieru_support = api.singbox_has_mieru(singbox_tags)
local has_ssh_support = api.singbox_has_ssh(singbox_tags)

o:value("anytls", "AnyTLS")
if has_ssh_support then
	o:value("ssh", "SSH")
end
if singbox_tags:find("with_naive_outbound") then
	o:value("naive", "NaïveProxy")
end
if is_sb_extended then
	o:value("snell", "Snell")
	if singbox_tags:find("with_masque") then
		o:value("masque", "Cloudflare MASQUE")
	end
	if has_mieru_support then
		o:value("mieru", "Mieru")
	end
	if singbox_tags:find("with_sudoku") then
		o:value("sudoku", "Sudoku")
	end
	if singbox_tags:find("with_trusttunnel") then
		o:value("trusttunnel", "TrustTunnel")
	end
elseif version_ge_1_15_0 and singbox_tags:find("with_quic") then
	o:value("masque", "MASQUE")
end
o:value("_urltest", "── " .. translate("Virtual Combo") .. ": " .. (is_sb_extended and (translate("URLTest") .. " / " .. translate("Fallback")) or translate("URLTest")))
o:value("_iface", "── " .. translate("Virtual Combo") .. ": " .. translate("Custom Interface"))
o:value("custom_json", "── " .. translate("Advanced") .. ": " .. translate("Custom Outbound JSON"))

local protocol_val = m:get(s.section, "protocol")
local formvalue_proto = s.fields["protocol"]:formvalue(s.section)
if formvalue_proto then
	protocol_val = formvalue_proto
end

local load_urltest_options = protocol_val == "_urltest"
local load_iface_options = protocol_val == "_iface"
local load_custom_json_options = protocol_val == "custom_json"
local load_normal_options = true
if load_urltest_options or load_iface_options or load_custom_json_options then
	load_normal_options = nil
end

local o_cjson = s:option(TextValue, "custom_outbound_json", translate("Custom Sing-Box Outbound JSON"),
	translate("Paste a standard Sing-Box outbound JSON object. Supports {{tag}}, {{detour}}, and {{interface}} placeholders; remote server addresses are extracted automatically for firewall anti-loop bypass while remaining fully compatible with Simple Shunt, URLTest groups, Chain Proxy, and Live Switchboard."))
o_cjson:depends({ protocol = "custom_json" })
o_cjson.rows = 12
o_cjson.wrap = "off"
o_cjson.placeholder = '{\n  "type": "vless",\n  "tag": "{{tag}}",\n  "server": "example.com",\n  "server_port": 443,\n  "uuid": "00000000-0000-0000-0000-000000000000",\n  "tls": { "enabled": true, "server_name": "example.com" }\n}'
o_cjson.validate = function(self, value, section)
	local ob, eps, err = api.parse_custom_outbound_json(value, "validate-tag", "", "")
	if not ob then
		if err == "missing_type" then
			return nil, translate("Custom outbound JSON must include a valid outbound \"type\" field.")
		elseif err == "invalid_server_port" then
			return nil, translate("Invalid \"server_port\": must be an integer between 1 and 65535 (not a string).")
		elseif err == "missing_server" or err == "missing_server_port" then
			return nil, translate("Standard proxy outbound requires non-empty \"server\" and integer \"server_port\".")
		elseif tostring(err):find("^reserved_tag:") then
			return nil, translate("Outbound \"tag\" conflicts with a reserved system tag; use {{tag}} or another name.")
		elseif tostring(err):find("^invalid_object_field:") then
			return nil, translate("Outbound sub-field (tls / transport / multiplex / uot) must be a JSON object.")
		end
		return nil, translate("Invalid JSON syntax in Custom Sing-Box Outbound JSON.")
	end
	if eps and eps[1] then
		m:set(section, "address", eps[1].server)
		m:set(section, "port", tostring(eps[1].port or 443))
	end
	return value
end

local o_cjson_chk = s:option(DummyValue, "_custom_outbound_validate_btn", " ")
o_cjson_chk:depends({ protocol = "custom_json" })
o_cjson_chk.rawhtml = true
o_cjson_chk.cfgvalue = function()
	local xml = require "luci.xml"
	return string.format([=[
		<div style="display:flex;flex-wrap:wrap;align-items:center;gap:8px;">
			<button type="button" class="btn cbi-button cbi-button-action" style="margin:0 !important;" onclick="pwValidateCustomOutboundJson(this)">✓ %s</button>
			<span id="pw_sb_ob_chk_res" style="font-size:12px;"></span>
		</div>
		<script type="text/javascript">//<![CDATA[
		window.pwValidateCustomOutboundJson = function(btn) {
			var ta = document.querySelector('textarea[name$=".custom_outbound_json"]');
			var resEl = document.getElementById("pw_sb_ob_chk_res");
			if (!ta || !resEl) return;
			var raw = ta.value.trim();
			if (!raw) {
				resEl.innerHTML = '<span class="pw-pill pw-pill-amber">⚠ %s</span>';
				return;
			}
			if (btn) btn.disabled = true;
			resEl.innerHTML = '<span style="opacity:0.75;">⏳ %s</span>';
			var fd = new FormData();
			fd.append("kind", "outbound");
			fd.append("content", raw);
			fetch(%q, { method: "POST", body: fd })
				.then(function(r) { return r.json(); })
				.then(function(d) {
					if (d && d.ok) {
						var epTxt = d.endpoint ? (' · <code>' + String(d.endpoint).replace(/[&<>]/g, "") + '</code>') : '';
						resEl.innerHTML = '<span class="pw-pill pw-pill-green">✓ ' + (d.message || "OK") + '</span>' + epTxt;
					} else {
						var em = (d && d.message) ? String(d.message).replace(/[&<>]/g, function(c){return ({"&":"&amp;","<":"&lt;",">":"&gt;"})[c];}) : "Error";
						resEl.innerHTML = '<span class="pw-pill pw-pill-red">✕ ' + em + '</span>';
					}
				})
				.catch(function() {
					resEl.innerHTML = '<span class="pw-pill pw-pill-red">✕ %s</span>';
				})
				.finally(function() { if (btn) btn.disabled = false; });
		};
		//]]></script>
	]=],
	xml.pcdata(translate("Validate with Sing-Box Core")),
	xml.pcdata(translate("Paste a JSON object first.")),
	xml.pcdata(translate("Checking with Sing-Box core...")),
	api.url("validate_singbox_json"),
	xml.pcdata(translate("Network Error")))
end

local netdev_list = api.get_network_devices()
local node_list = api.get_node_list()

if load_urltest_options then -- [[ URLTest Start ]]
	if is_sb_extended then
		o = s:option(ListValue, "urltest_group_type", translate("Group Strategy"),
			translate("URLTest probes latency periodically to pick the fastest node; Fallback sends zero periodic probes and strictly stays on the primary node until real traffic fails."))
		o:depends({ protocol = "_urltest" })
		o.default = "urltest"
		o:value("urltest", translate("URLTest (Latency Auto-Select)"))
		o:value("fallback", translate("Fallback (Ordered Failover · Zero Probe Traffic)"))
	end

	o = s:option(ListValue, "node_add_mode", translate("Node Addition Method"))
	o:depends({ protocol = "_urltest" })
	o.default = "manual"
	o:value("manual", translate("Manual"))
	o:value("batch", translate("Batch"))

	o = s:option(MultiValue, "urltest_node", translate("URLTest node list"), translate("List of nodes to test, <a target='_blank' href='https://sing-box.sagernet.org/configuration/outbound/urltest'>document</a>"))
	o:depends({ node_add_mode = "manual" })
	o.widget = "checkbox"
	o.cast = "table"
	o.template = m:template_path("/cbi/nodes_multivalue")
	o.group = {}
	for k1, v1 in pairs(node_list) do
		if k1 == "socks_list" or k1 == "normal_list" then
			for i, v in ipairs(v1) do
				o:value(v.id, v.remark)
				o.group[#o.group+1] = v.group or ""
			end
		end
	end
	o.validate = function(self, value, section)
		if api.has_node_cycle(section, { protocol = "_urltest", node_add_mode = "manual", urltest_node = value }) then
			return nil, translate("Policy group or Chain Proxy cycle detected! Please avoid circular references.")
		end
		return value
	end

	o = s:option(MultiValue, "node_group", translate("Select Group"),
		translate("Leave all unchecked to dynamically match across all subscriptions and groups."))
	o:depends({ node_add_mode = "batch" })
	o.widget = "checkbox"
	o:value("default", translate("default"))
	for k, v in pairs(groups) do
		o:value(api.UrlEncode(k), k)
	end

	o = s:option(Value, "node_match_rule", translate("Node Matching Rules"))
	o:depends({ node_add_mode = "batch" })
	local descrStr = "Example: <code>^A && B && !C && D$</code><br>"
	descrStr = descrStr .. "This means the node remark must start with A (^), include B, exclude C (!), and end with D ($).<br>"
	descrStr = descrStr .. "Conditions are joined by <code>&&</code> (AND), and their order does not affect the result.<br>"
	descrStr = descrStr .. "Multiple groups can be separated by <code>||</code> (OR), matching succeeds if any group matches.<br>"
	descrStr = descrStr .. "Example: <code>A && B || C && D</code> means (A AND B) OR (C AND D)."
	o.description = translate(descrStr)

	o = s:option(Flag, "urltest_exclude_info", translate("Exclude Info & Quota Nodes"),
		translate("Automatically skip non-proxy informational entries such as remaining traffic, expiration date, website, or maintenance notices."))
	o:depends({ node_add_mode = "batch" })
	o.default = "1"
	o.rmempty = false

	o = s:option(Flag, "urltest_exclude_mult", translate("Exclude High-Multiplier Nodes"),
		translate("Automatically skip nodes marked with 2x, 3x, or high-multiplier tags so background probing and switching never burn premium quota."))
	o:depends({ node_add_mode = "batch" })
	o.default = "0"
	o.rmempty = false

	o = s:option(Flag, "urltest_safe_only", translate("Only Safe Encrypted Nodes"),
		translate("Automatically exclude public plaintext nodes and unpinned allowInsecure TLS nodes from this group (private LAN and Tailscale hosts remain exempt)."))
	o:depends({ node_add_mode = "batch" })
	o.default = "0"
	o.rmempty = false

	o = s:option(ListValue, "urltest_keep_top", translate("Keep-Top Smart Slimming"),
		translate("Load only the fastest Top-N nodes into Sing-Box runtime to save RAM and background probe traffic on large subscriptions. Includes a 3-layer cold-boot safety lock: ★ favorites stay pinned first, and cold reboots fall back to sorted UCI order automatically."))
	o:depends({ node_add_mode = "batch" })
	o.default = "0"
	o:value("0", translate("Load All Matched Nodes (Unlimited)"))
	o:value("5", translate("Keep Top 5 Fastest Nodes"))
	o:value("10", translate("Keep Top 10 Fastest Nodes (Recommended for <=256MB RAM)"))
	o:value("15", translate("Keep Top 15 Fastest Nodes"))
	o:value("20", translate("Keep Top 20 Fastest Nodes"))
	o:value("30", translate("Keep Top 30 Fastest Nodes"))

	if is_sb_extended then
		o = s:option(Value, "urltest_priority_filter", translate("Primary Priority Tier Keywords (Failover Tiers)"),
			translate("Optional. Nodes matching this rule (e.g. IEPL || 专线 || HK) form Tier 1 and are always preferred while healthy; remaining matched nodes automatically form Tier 2 backup failover. Gracefully degrades to single-tier URLTest if either tier is empty."))
		o:depends({ protocol = "_urltest", urltest_group_type = "urltest" })
		o.placeholder = "IEPL || 专线"
	end

	local o_ut_prev = s:option(DummyValue, "_urltest_live_preview", translate("Live Matched Nodes Preview"))
	o_ut_prev:depends({ node_add_mode = "batch" })
	o_ut_prev.rawhtml = true
	o_ut_prev.cfgvalue = function(self, section)
		return string.format([[
			<div id="pw_ut_batch_preview_box" style="padding:9px 12px;border-radius:8px;border:1px solid var(--pw-sub-border,rgba(127,127,127,0.24));background:var(--pw-sub-surface,rgba(127,127,127,0.05));font-size:12px;">
				<span style="opacity:0.75;">%s</span>
			</div>
			<script type="text/javascript">
			(function() {
				var secId = %q;
				var previewUrl = %q;
				var timer = null;
				function esc(s) {
					return String(s == null ? "" : s).replace(/[&<>"']/g, function(c) {
						return ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c];
					});
				}
				function collectGroups() {
					var checked = [];
					document.querySelectorAll('input[type="checkbox"][name*="node_group"]:checked').forEach(function(cb) {
						if (cb.value) checked.push(cb.value);
					});
					return checked.join(" ");
				}
				function runPreview() {
					var box = document.getElementById("pw_ut_batch_preview_box");
					if (!box) return;
					var ruleEl = document.querySelector('input[name$=".node_match_rule"], input[name$="singbox_node_match_rule"]');
					var exInfoEl = document.querySelector('input[type="checkbox"][name$="urltest_exclude_info"]');
					var exMultEl = document.querySelector('input[type="checkbox"][name$="urltest_exclude_mult"]');
					var safeEl = document.querySelector('input[type="checkbox"][name$="urltest_safe_only"]');
					var keepTopEl = document.querySelector('select[name$="urltest_keep_top"]');
					var prioEl = document.querySelector('input[name$="urltest_priority_filter"]');
					var fd = new FormData();
					fd.append("id", secId);
					fd.append("node_group", collectGroups());
					fd.append("node_match_rule", ruleEl ? ruleEl.value : "");
					fd.append("urltest_exclude_info", (!exInfoEl || exInfoEl.checked) ? "1" : "0");
					fd.append("urltest_exclude_mult", (exMultEl && exMultEl.checked) ? "1" : "0");
					fd.append("urltest_safe_only", (safeEl && safeEl.checked) ? "1" : "0");
					fd.append("urltest_keep_top", keepTopEl ? keepTopEl.value : "0");
					fd.append("urltest_priority_filter", prioEl ? prioEl.value : "");
					fetch(previewUrl, { method: "POST", body: fd })
						.then(function(r) { return r.json(); })
						.then(function(res) {
							if (!res || !res.ok) return;
							if (!res.count) {
								box.innerHTML = '<span class="pw-pill pw-pill-amber">0 %s</span> <span style="opacity:0.78;margin-left:6px;">%s</span>';
								return;
							}
							var chips = (res.samples || []).map(function(nm) {
								return '<span class="pw-pill pw-pill-slate" style="font-size:11px;">' + esc(nm) + '</span>';
							}).join(" ");
							var more = res.count > (res.samples || []).length ? (' <span style="opacity:0.7;">+' + (res.count - res.samples.length) + '</span>') : '';
							var tierInfo = (res.tier1_count > 0 && res.tier2_count > 0)
								? (' <span class="pw-pill pw-pill-blue">Tier 1: ' + res.tier1_count + ' → Tier 2: ' + res.tier2_count + '</span>')
								: '';
							box.innerHTML = '<div style="margin-bottom:6px;"><span class="pw-pill pw-pill-green">✓ %s: ' + res.count + '</span>' + tierInfo + '</div>'
								+ '<div style="display:flex;flex-wrap:wrap;gap:5px;">' + chips + more + '</div>';
						}).catch(function(){});
				}
				function schedule() {
					if (timer) clearTimeout(timer);
					timer = setTimeout(runPreview, 180);
				}
				document.addEventListener("DOMContentLoaded", function() {
					setTimeout(runPreview, 120);
					document.addEventListener("input", function(e) {
						if (e.target && e.target.name && (e.target.name.indexOf("node_match_rule") !== -1 || e.target.name.indexOf("urltest_priority_filter") !== -1)) schedule();
					});
					document.addEventListener("change", function(e) {
						if (e.target && e.target.name && /(node_group|urltest_exclude_|node_add_mode)/.test(e.target.name)) schedule();
					});
				});
			})();
			</script>
		]],
		translate("Evaluating dynamic matching rules..."),
		tostring(section or ""),
		api.url("preview_batch_group"),
		translate("matched nodes"),
		translate("Enter a keyword rule or select a subscription group above."),
		translate("Matched Nodes"))
	end


	if is_sb_extended then
		o = s:option(Value, "fallback_blacklist_timeout", translate("Failure Blacklist Timeout"),
			translate("Cooldown duration before a failed node is retried (e.g. 1m, 30s, 5m)."))
		o:depends({ protocol = "_urltest", urltest_group_type = "fallback" })
		o.default = "1m"
		o.placeholder = "1m"
	end

	local ut_only_dep = is_sb_extended and { protocol = "_urltest", urltest_group_type = "urltest" } or { protocol = "_urltest" }
	o = s:option(Value, "urltest_interval", translate("Test interval"))
	o:depends(ut_only_dep)
	o.default = "3m"
	o.placeholder = "3m"
	o.description = translate("The interval between initiating probes.") .. "<br>" ..
			translate("The time format is numbers + units, such as '10s', '2h45m', and the supported time units are <code>s</code>, <code>m</code>, <code>h</code>, which correspond to seconds, minutes, and hours, respectively.") .. "<br>" ..
			translate("When the unit is not filled in, it defaults to seconds.") .. "<br>" ..
			translate("Test interval must be less or equal than idle timeout.")

	o = s:option(Value, "urltest_tolerance", translate("Test tolerance"), translate("The test tolerance in milliseconds."))
	o:depends(ut_only_dep)
	o.datatype = "uinteger"
	o.placeholder = "50"
	o.default = "50"

	o = s:option(Value, "urltest_idle_timeout", translate("Idle timeout"))
	o:depends(ut_only_dep)
	o.placeholder = "30m"
	o.default = "30m"
	o.description = translate("The idle timeout.") .. "<br>" ..
			translate("The time format is numbers + units, such as '10s', '2h45m', and the supported time units are <code>s</code>, <code>m</code>, <code>h</code>, which correspond to seconds, minutes, and hours, respectively.") .. "<br>" ..
			translate("When the unit is not filled in, it defaults to seconds.")

	o = s:option(Flag, "urltest_interrupt_exist_connections", translate("Interrupt existing connections"))
	o:depends(ut_only_dep)
	o.default = "0"
	o.description = translate("Interrupt existing connections when the selected outbound has changed.")
end -- [[ URLTest End ]]

if load_iface_options then -- [[ 自定义接口 Start ]]
	o = s:option(Value, "iface", translate("Interface"))
	o:depends({ protocol = "_iface" })
	for _, d in ipairs(netdev_list) do
		o:value(d.name, d.label)
	end
end


if load_normal_options then

o = s:option(Value, "address", translate("Address (Support Domain Name)"),
	is_sb_extended and translate("Leave blank on Cloudflare WARP / MASQUE to auto-select official endpoint.") or nil)
o.validate = function(self, value)
	local v = api.normalize_net_token(value or "", "nospace"):gsub("^%[", ""):gsub("%]$", "")
	return v
end

o = s:option(Value, "port", translate("Port"))
o.validate = function(self, value)
	local v = api.normalize_net_token(value or "", "nospace")
	if api.datatypes.port(v) then return v end
	return nil, translate("Invalid port number.")
end

o = s:option(Value, "override_address", translate("Override Dial Address (Keep Original SNI)"),
	translate("Optional clean CDN IP or transit domain to dial instead of the server address above. Original TLS SNI and WebSocket/HTTP Host headers are preserved automatically, firewall anti-loop bypass is synced, and subscription refreshes never overwrite it."))
o.placeholder = translate("Leave blank to dial original server address")
o.validate = function(self, value)
	return api.normalize_net_token(value or "", "nospace"):gsub("^%[", ""):gsub("%]$", "")
end

o = s:option(Value, "uuid", translate("ID"))
o.password = true
o:depends({ protocol = "vmess" })
o:depends({ protocol = "vless" })
o:depends({ protocol = "tuic" })

local has_naive_outbound = (singbox_tags:find("with_naive_outbound") ~= nil)
local has_upstream_masque = ((not is_sb_extended) and version_ge_1_15_0 and singbox_tags:find("with_quic") ~= nil)
local has_extended_masque = (is_sb_extended and singbox_tags:find("with_masque") ~= nil)

o = s:option(Value, "username", translate("Username"))
o:depends({ protocol = "http" })
o:depends({ protocol = "socks" })
if has_ssh_support then o:depends({ protocol = "ssh" }) end
if has_naive_outbound then o:depends({ protocol = "naive" }) end
if is_sb_extended then
	if has_mieru_support then o:depends({ protocol = "mieru" }) end
	if singbox_tags:find("with_trusttunnel") then o:depends({ protocol = "trusttunnel" }) end
elseif has_upstream_masque then
	o:depends({ protocol = "masque" })
end

o = s:option(Value, "password", translate("Password"))
o.password = true
o:depends({ protocol = "http" })
o:depends({ protocol = "socks" })
o:depends({ protocol = "shadowsocks" })
o:depends({ protocol = "trojan" })
o:depends({ protocol = "tuic" })
o:depends({ protocol = "anytls" })
if has_ssh_support then o:depends({ protocol = "ssh" }) end
if has_naive_outbound then o:depends({ protocol = "naive" }) end
if is_sb_extended then
	if has_mieru_support then o:depends({ protocol = "mieru" }) end
	if singbox_tags:find("with_trusttunnel") then o:depends({ protocol = "trusttunnel" }) end
elseif has_upstream_masque then
	o:depends({ protocol = "masque" })
end

-- [[ Cloudflare WARP & MASQUE / Mieru / Sudoku / TrustTunnel ]] --
if is_sb_extended then
	if singbox_tags:find("with_wireguard") then
		o = s:option(Value, "warp_license", translate("WARP+ License Key"),
			translate("Optional. Leave blank to auto-register a free Cloudflare WARP profile and cache it automatically."))
		o.password = true
		o:depends({ protocol = "warp" })

		o = s:option(Value, "warp_private_key", translate("Private Key"),
			translate("Optional existing WARP private key. Leave blank for zero-config auto-registration."))
		o.password = true
		o:depends({ protocol = "warp" })

		o = s:option(Flag, "warp_amnezia", translate("AmneziaWG Obfuscation"),
			translate("Enable junk packet & handshake header obfuscation to bypass ISP WireGuard DPI blocking."))
		o.default = "0"
		o:depends({ protocol = "warp" })
	end

	if singbox_tags:find("with_masque") then
		o = s:option(ListValue, "masque_network", translate("Transport"))
		o.default = "h3"
		o:value("h3", "HTTP/3 QUIC (Recommended)")
		o:value("h2", "HTTP/2 TLS (TCP Fallback)")
		o:value("h3-l4proxy", "HTTP/3 L4Proxy")
		o:depends({ protocol = "masque" })

		o = s:option(Value, "masque_license", translate("WARP+ License Key"),
			translate("Optional. Leave blank to auto-register a free Cloudflare MASQUE profile and cache it automatically."))
		o.password = true
		o:depends({ protocol = "masque" })

		o = s:option(Value, "masque_private_key", translate("Private Key"),
			translate("Optional ECDSA/WireGuard private key. Leave blank for zero-config auto-registration."))
		o.password = true
		o:depends({ protocol = "masque" })
	end

	if singbox_tags:find("with_wireguard") or singbox_tags:find("with_masque") then
		local o_wp = s:option(DummyValue, "_warp_endpoint_helper", translate("Clean Endpoint & Anti-DPI Helper"))
		if singbox_tags:find("with_wireguard") then o_wp:depends({ protocol = "warp" }); o_wp:depends({ protocol = "wireguard" }) end
		if singbox_tags:find("with_masque") then o_wp:depends({ protocol = "masque" }) end
		o_wp.rawhtml = true
		o_wp.cfgvalue = function()
			return string.format([[
				<div style="display:flex;flex-wrap:wrap;align-items:center;gap:6px;">
					<button type="button" class="btn cbi-button cbi-button-action" style="margin:0 !important;" onclick="window.pwProbeWarpEndpoints && window.pwProbeWarpEndpoints(this)">🔍 %s</button>
					<button type="button" class="btn cbi-button cbi-button-neutral" style="margin:0 !important;" onclick="window.pwGenAmneziaAntiDpi && window.pwGenAmneziaAntiDpi()">🎲 %s</button>
				</div>
				<div id="pw_warp_probe_res" style="margin-top:6px;font-size:12px;display:none;"></div>
				<script type="text/javascript">
				(function() {
					var probeUrl = %q;
					window.pwApplyWarpSeed = function(addr, port) {
						var aEl = document.querySelector('input[name$=".address"], input[name$="singbox_address"]');
						var pEl = document.querySelector('input[name$=".port"], input[name$="singbox_port"]');
						if (aEl) { aEl.value = addr; aEl.dispatchEvent(new Event("change", { bubbles: true })); }
						if (pEl && port) { pEl.value = String(port); pEl.dispatchEvent(new Event("change", { bubbles: true })); }
						if (window.pwToast) window.pwToast("✓ " + addr + ":" + port, "ok");
					};
					window.pwProbeWarpEndpoints = function(btn) {
						var box = document.getElementById("pw_warp_probe_res");
						var protoSel = document.querySelector('select[name$=".protocol"], select[name$="singbox_protocol"]');
						var pMode = (protoSel && protoSel.value === "masque") ? "masque" : "warp";
						if (btn) btn.disabled = true;
						if (box) { box.style.display = "block"; box.textContent = "⏳ %s"; }
						var fd = new FormData();
						fd.append("protocol", pMode);
						fetch(probeUrl, { method: "POST", body: fd }).then(function(r) { return r.json(); }).then(function(res) {
							if (btn) btn.disabled = false;
							if (!box) return;
							var eps = (res && res.endpoints) || [];
							if (!eps.length) { box.innerHTML = '<span class="pw-pill pw-pill-amber">%s</span>'; return; }
							box.innerHTML = eps.slice(0, 6).map(function(e) {
								return '<button type="button" class="pw-bare-btn pw-pill pw-pill-green" style="margin:2px 4px 2px 0;cursor:pointer;" onclick="window.pwApplyWarpSeed(' + JSON.stringify(e.address) + ',' + Number(e.port) + ')">⚡ ' + e.display + ' (' + e.rtt_ms + ' ms)</button>';
							}).join("");
						}).catch(function() { if (btn) btn.disabled = false; });
					};
					window.pwGenAmneziaAntiDpi = function() {
						var chk = document.querySelector('input[type="checkbox"][name$="warp_amnezia"], input[type="checkbox"][name$="wireguard_amnezia"]');
						if (chk && !chk.checked) { chk.click(); }
						setTimeout(function() {
							var setF = function(suf, val) {
								var el = document.querySelector('input[name$="' + suf + '"]');
								if (el) { el.value = String(val); el.dispatchEvent(new Event("change", { bubbles: true })); }
							};
							setF("amnezia_jc", 4 + Math.floor(Math.random() * 4));
							setF("amnezia_jmin", 40);
							setF("amnezia_jmax", 120);
							setF("amnezia_i1", "<b 0xc700000001><rc 8><t><r 16>");
							if (window.pwToast) window.pwToast("✓ %s", "ok");
						}, 60);
					};
				})();
				</script>
			]],
			translate("Probe Clean WARP Endpoints"),
			translate("Generate Anti-DPI Amnezia Params"),
			api.url("probe_warp_endpoints"),
			translate("Probing 12 curated official endpoints (rate-limited <=3 concurrency)..."),
			translate("No direct WARP endpoints reachable on WAN; use WARP Clean Exit via an upstream proxy instead."),
			translate("Generated anti-DPI AmneziaWG obfuscation parameters"))
		end
	end

	if has_mieru_support then
		o = s:option(ListValue, "mieru_transport", translate("Transport"))
		o.default = "TCP"
		o:value("TCP", "TCP")
		o:value("UDP", "UDP")
		o:depends({ protocol = "mieru" })

		o = s:option(Value, "mieru_port_range", translate("Port hopping range"),
			translate("Optional port range(s) such as 2000-2010,3000-3005. Can be used instead of or alongside single Port."))
		o:depends({ protocol = "mieru" })

		o = s:option(ListValue, "mieru_multiplexing", translate("Multiplex"))
		o.default = "MULTIPLEXING_LOW"
		o:value("MULTIPLEXING_OFF", translate("Disable"))
		o:value("MULTIPLEXING_LOW", "Low (Recommended)")
		o:value("MULTIPLEXING_MIDDLE", "Middle")
		o:value("MULTIPLEXING_HIGH", "High")
		o:depends({ protocol = "mieru" })

		o = s:option(ListValue, "mieru_handshake_mode", translate("Handshake Mode"))
		o.default = ""
		o:value("", translate("Default"))
		o:value("HANDSHAKE_STANDARD", "Standard")
		o:value("HANDSHAKE_NO_WAIT", "0-RTT No-Wait")
		o:depends({ protocol = "mieru" })
	end

	if singbox_tags:find("with_sudoku") then
		o = s:option(Value, "sudoku_key", translate("Key"))
		o.password = true
		o:depends({ protocol = "sudoku" })

		o = s:option(ListValue, "sudoku_aead", translate("Encrypt Method"))
		o.default = "chacha20-poly1305"
		o:value("chacha20-poly1305")
		o:value("aes-128-gcm")
		o:value("none")
		o:depends({ protocol = "sudoku" })

		o = s:option(ListValue, "sudoku_table_type", translate("Table Type"))
		o.default = "prefer_ascii"
		o:value("prefer_ascii", "prefer_ascii")
		o:value("prefer_entropy", "prefer_entropy")
		o:value("up_ascii_down_entropy", "up_ascii_down_entropy")
		o:value("up_entropy_down_ascii", "up_entropy_down_ascii")
		o:depends({ protocol = "sudoku" })

		o = s:option(Flag, "sudoku_http_mask", "HTTP Mask")
		o.default = "1"
		o:depends({ protocol = "sudoku" })

		o = s:option(ListValue, "sudoku_http_mask_mode", translate("HTTP Mask Mode"))
		o.default = "auto"
		o:value("auto", "auto")
		o:value("stream", "stream")
		o:value("poll", "poll")
		o:value("ws", "ws")
		o:value("legacy", "legacy")
		o:depends({ protocol = "sudoku", sudoku_http_mask = true })

		o = s:option(Value, "sudoku_http_mask_host", translate("HTTP Host"))
		o:depends({ protocol = "sudoku", sudoku_http_mask = true })

		o = s:option(Value, "sudoku_path_root", translate("Path Prefix"))
		o:depends({ protocol = "sudoku", sudoku_http_mask = true })
	end

	if singbox_tags:find("with_trusttunnel") then
		if singbox_tags:find("with_quic") then
			o = s:option(Flag, "trusttunnel_quic", "HTTP/3 QUIC")
			o.default = "0"
			o:depends({ protocol = "trusttunnel" })
		end
		o = s:option(Flag, "trusttunnel_health_check", translate("Health Check"))
		o.default = "1"
		o:depends({ protocol = "trusttunnel" })
	end
end

-- [[ MASQUE (Upstream 1.15) ]] --
if has_upstream_masque then
	o = s:option(Value, "masque_path", translate("MASQUE Path"))
	o:depends({ protocol = "masque" })

	o = s:option(TextValue, "masque_headers", translate("Custom HTTP Headers"))
	o.rows = 5
	o.wrap = "off"
	o:depends({ protocol = "masque" })
	o.cfgvalue = function(self, section)
		return (m:get(section, "masque_headers") or ""):gsub("\\n", "\n")
	end
	o.validate = function(self, value)
		value = api.trim(value):gsub("\r\n", "\n"):gsub("\r", "\n")
		local headers = {}
		for line in value:gmatch("[^\n]+") do
			if api.trim(line) ~= "" then
				local key = line:match("^%s*([^:]+):")
				key = key and api.trim(key):lower()
				if not key or not key:match("^[!#$%%&'*+%.%^_`|~%w%-]+$") or headers[key] then
					return nil, translate("Not true format, please re-enter!") .. " (" .. line .. ")"
				end
				headers[key] = true
			end
		end
		return value:gsub("\n", "\\n")
	end
end

-- snell
if is_sb_extended then
	s.fields["password"]:depends({ protocol = "snell", snell_version = "6" })

	o = s:option(Value, "snell_psk", translate("Pre shared key"))
	o.password = true
	o.rmempty = false
	o:depends({ protocol = "snell" })

	o = s:option(ListValue, "snell_version", translate("Version"))
	o:value("4")
	o:value("6")
	o:depends({ protocol = "snell" })

	o = s:option(Flag, "snell_reuse", translate("Connection Reuse"))
	o:depends({ protocol = "snell" })

	o = s:option(ListValue, "snell_network", translate("Transport"))
	o:value("", "TCP UDP")
	o:value("tcp", "TCP")
	o:value("udp", "UDP")
	o:depends({ protocol = "snell" })

	o = s:option(ListValue, "snell_obfs_mode", translate("Camouflage Type"))
	o:value("none")
	o:value("http")
	o:value("tls")
	o:depends({ protocol = "snell", snell_version = "4" })

	o = s:option(Value, "snell_obfs_host", translate("HTTP Host"))
	o:depends({ protocol = "snell", snell_version = "4", snell_obfs_mode = "http" })
	o:depends({ protocol = "snell", snell_version = "4", snell_obfs_mode = "tls" })

	o = s:option(ListValue, "snell_mode", translate("Mode"))
	o:value("default")
	o:value("unshaped")
	o:value("unsafe-raw")
	o:depends({ protocol = "snell", snell_version = "6" })
end

o = s:option(ListValue, "security", translate("Encrypt Method"))
for a, t in ipairs(security_list) do o:value(t) end
o:depends({ protocol = "vmess" })

o = s:option(ListValue, "ss_method", translate("Encrypt Method"))
o.rewrite_option = "method"
for a, t in ipairs(ss_method_new_list) do o:value(t) end
for a, t in ipairs(ss_method_old_list) do o:value(t) end
o:depends({ protocol = "shadowsocks" })

o = s:option(Flag, "uot", translate("UDP over TCP"))
o:depends({ protocol = "socks" })
o:depends({ protocol = "shadowsocks" })
if has_naive_outbound then o:depends({ protocol = "naive" }) end

if tonumber((s1.val and s1.val["alter_id"]) or 0) > 0 then
	o = s:option(Value, "alter_id", "Alter ID (Legacy)")
	o.datatype = "uinteger"
	o.default = "0"
	o:depends({ protocol = "vmess" })
end

o = s:option(Flag, "global_padding", "global_padding", translate("Protocol parameter. Will waste traffic randomly if enabled."))
o.default = "0"
o:depends({ protocol = "vmess" })

o = s:option(Flag, "authenticated_length", "authenticated_length", translate("Protocol parameter. Enable length block encryption."))
o.default = "0"
o:depends({ protocol = "vmess" })

o = s:option(Value, "encryption", translate("Encrypt Method") .. " (encryption)")
o.default = "none"
o.placeholder = "none"
o:depends({ protocol = "vless" })
o.validate = function(self, value)
	value = api.trim(value or "")
	return (value == "" and "none" or value)
end

o = s:option(ListValue, "flow", translate("flow"))
o.default = ""
o:value("", translate("Disable"))
o:value("xtls-rprx-vision")
o:depends({ protocol = "vless" })

if singbox_tags:find("with_quic") and is_legacy_hy1 then
	o = s:option(Value, "hysteria_hop", translate("Port hopping range"))
	o.description = translate("Format as 1000:2000 or 1000-2000 Multiple groups are separated by commas (,).")
	o:depends({ protocol = "hysteria" })

	o = s:option(Value, "hysteria_hop_interval", translate("Hop Interval(second)"), translate("Example:") .. "30 (≥5)")
	o.datatype = "uinteger"
	o.placeholder = "30"
	o.default = "30"
	o:depends({ protocol = "hysteria" })

	o = s:option(Value, "hysteria_obfs", translate("Obfs Password"))
	o:depends({ protocol = "hysteria" })

	o = s:option(ListValue, "hysteria_auth_type", translate("Auth Type"))
	o:value("disable", translate("Disable"))
	o:value("string", translate("STRING"))
	o:value("base64", translate("BASE64"))
	o:depends({ protocol = "hysteria" })

	o = s:option(Value, "hysteria_auth_password", translate("Auth Password"))
	o.password = true
	o:depends({ protocol = "hysteria", hysteria_auth_type = "string"})
	o:depends({ protocol = "hysteria", hysteria_auth_type = "base64"})

	o = s:option(Value, "hysteria_up_mbps", translate("Max upload Mbps"))
	o.default = "10"
	o:depends({ protocol = "hysteria" })

	o = s:option(Value, "hysteria_down_mbps", translate("Max download Mbps"))
	o.default = "50"
	o:depends({ protocol = "hysteria" })

	o = s:option(Value, "hysteria_recv_window_conn", translate("QUIC stream receive window") .. " (MB)")
	o:depends({ protocol = "hysteria" })

	o = s:option(Value, "hysteria_recv_window", translate("QUIC connection receive window") .. " (MB)")
	o:depends({ protocol = "hysteria" })

	o = s:option(Flag, "hysteria_disable_mtu_discovery", translate("Disable MTU detection"))
	o:depends({ protocol = "hysteria" })
end

if singbox_tags:find("with_quic") then
	o = s:option(ListValue, "tuic_congestion_control", translate("Congestion control algorithm"))
	o.default = "cubic"
	o:value("bbr", translate("BBR"))
	o:value("cubic", translate("CUBIC"))
	o:value("new_reno", translate("New Reno"))
	o:depends({ protocol = "tuic" })

	o = s:option(ListValue, "tuic_udp_relay_mode", translate("UDP relay mode"))
	o.default = "native"
	o:value("native", translate("native"))
	o:value("quic", translate("QUIC"))
	o:depends({ protocol = "tuic" })

	o = s:option(Flag, "tuic_zero_rtt_handshake", translate("Enable 0-RTT QUIC handshake"))
	o.default = "0"
	o:depends({ protocol = "tuic" })

	o = s:option(Value, "tuic_heartbeat", translate("Heartbeat interval(second)"))
	o.datatype = "uinteger"
	o.default = "3"
	o:depends({ protocol = "tuic" })

	o = s:option(ListValue, "tuic_alpn", translate("QUIC TLS ALPN"))
	o.default = "default"
	o:value("default", translate("Default"))
	o:value("h3")
	o:value("h2")
	o:value("h3,h2")
	o:value("http/1.1")
	o:value("h2,http/1.1")
	o:value("h3,h2,http/1.1")
	o:value("spdy/3.1")
	o:value("h3,spdy/3.1")
	o:depends({ protocol = "tuic" })
end

if singbox_tags:find("with_quic") then
	o = s:option(Value, "hysteria2_hop", translate("Port hopping range"))
	o.description = translate("Format as 1000:2000 or 1000-2000 Multiple groups are separated by commas (,).")
	o:depends({ protocol = "hysteria2", hysteria2_realms = false })

	o = s:option(Value, "hysteria2_hop_interval", translate("Hop Interval(second)"), translate("Supports a fixed value or a random range (e.g., 30, 5-30), minimum 5."))
	o.datatype = "or(uinteger,portrange)"
	o.placeholder = "30"
	o.default = "30"
	o:depends({ protocol = "hysteria2", hysteria2_realms = false })

	o = s:option(Flag, "hysteria2_realms", translate("Realms"))
	o.default = "0"
	o:depends({ protocol = "hysteria2" })

	o = s:option(Value, "hysteria2_realm_url", translate("Realm URL"), translate("Example:") .. "realm://public@realm.hy2.io/your-realm-name")
	o:depends({ hysteria2_realms = "1" })
	o.validate = function(self, value)
		value = api.trim(value)
		local realm = api.parse_realm_uri(value)
		if realm then return value end
		return nil, translate("Invalid Realm URL.")
	end

	o = s:option(DynamicList, "hysteria2_realm_stun", translate("Realm STUN"))
	o.default = { "stun.sip.us:3478", "stun.nextcloud.com:3478", "global.stun.twilio.com:3478" }
	o:depends({ hysteria2_realms = "1" })

	o = s:option(Flag, "hysteria2_realm_upnp", translate("Enable") .. " UPnP/NAT-PMP", translate("Enable UPnP/NAT-PMP port mapping on your gateway to improve hole punching success."))
	o.default = "0"
	o:depends({ hysteria2_realms = "1" })

	o = s:option(Value, "hysteria2_auth_password", translate("Auth Password"))
	o.password = true
	o:depends({ protocol = "hysteria2"})

	o = s:option(ListValue, "hysteria2_obfs_type", translate("Obfs Type"))
	o:value("", translate("Disable"))
	o:value("salamander")
	o:value("gecko")
	o:depends({ protocol = "hysteria2" })

	o = s:option(Value, "hysteria2_obfs_password", translate("Obfs Password"))
	o.password = true
	o:depends({ hysteria2_obfs_type = "salamander" })
	o:depends({ hysteria2_obfs_type = "gecko" })

	o = s:option(Value, "hysteria2_obfs_MinPacketSize", translate("Gecko Packet Size (min)"))
	o.datatype = "uinteger"
	o.placeholder = "512"
	o.default = "512"
	o:depends({ hysteria2_obfs_type = "gecko" })

	o = s:option(Value, "hysteria2_obfs_MaxPacketSize", translate("Gecko Packet Size (max)"))
	o.datatype = "uinteger"
	o.placeholder = "1200"
	o.default = "1200"
	o:depends({ hysteria2_obfs_type = "gecko" })

	o = s:option(Value, "hysteria2_up_mbps", translate("Max upload Mbps"), translate("Leave blank to use BBR anti-loss congestion control by default (recommended for evening ISP UDP QoS); fill a value only to force Brutal fixed-rate sending."))
	o:depends({ protocol = "hysteria2" })

	o = s:option(Value, "hysteria2_down_mbps", translate("Max download Mbps"))
	o:depends({ protocol = "hysteria2" })

	o = s:option(Value, "hysteria2_stream_recv_win", translate("QUIC stream receive window") .. " (MB)")
	o.datatype = "range(1,1000)"
	o.placeholder = "8"
	o:depends({ protocol = "hysteria2" })

	o = s:option(Value, "hysteria2_conn_recv_win", translate("QUIC connection receive window") .. " (MB)")
	o.datatype = "range(1,1000)"
	o.placeholder = "20"
	o:depends({ protocol = "hysteria2" })

	o = s:option(Value, "hysteria2_idle_timeout", translate("Idle Timeout"), translate("Units:seconds") .. " (4~120)")
	o.datatype = "range(4,120)"
	o:depends({ protocol = "hysteria2"})

	o = s:option(Value, "hysteria2_keep_alive_period", translate("QUIC KeepAlive interval"), translate("Units:seconds") .. " (2~60)")
	o.datatype = "range(2,60)"
	o:depends({ protocol = "hysteria2"})

	o = s:option(Flag, "hysteria2_disable_mtu_discovery", translate("Disable MTU detection"))
	o.default = "0"
	o:depends({ protocol = "hysteria2"})

	o = s:option(ListValue, "hysteria2_bbr_profile", translate("BBR Congestion Profile"))
	o.default = ""
	o:value("", translate("Default") .. " (standard)")
	o:value("conservative", "conservative")
	o:value("standard", "standard")
	o:value("aggressive", "aggressive")
	o:depends({ protocol = "hysteria2" })

	o = s:option(Flag, "hysteria2_disable_chrome_parrot", translate("Disable Chrome QUIC Parrot"),
		translate("Sing-Box 1.14+ mimics Chrome QUIC handshake by default, which fails against servers using Ed25519 TLS certificates. Enable this option if handshake fails on Ed25519 servers."))
	o.default = "0"
	o:depends({ protocol = "hysteria2" })
end

-- [[ SSH config start ]] --
if has_ssh_support then
	o = s:option(TextValue, "ssh_priv_key", translate("Private Key"))
	o.rows = 5
	o.wrap = "off"
	o:depends({ protocol = "ssh" })
	o.validate = function(self, value)
		value = api.trim(value):gsub("\r\n", "\n"):gsub("[ \t]*\n[ \t]*", "\n"):gsub("\n+", "\n")
		return value
	end

	o = s:option(Value, "ssh_priv_key_pp", translate("Private Key Passphrase"))
	o.password = true
	o:depends({ protocol = "ssh" })

	o = s:option(DynamicList, "ssh_host_key", translate("Host Key"), translate("Accept any if empty."))
	o:depends({ protocol = "ssh" })

	o = s:option(DynamicList, "ssh_host_key_algo", translate("Host Key Algorithms"))
	o:depends({ protocol = "ssh" })

	o = s:option(Value, "ssh_client_version", translate("Client Version"), translate("Random version will be used if empty."))
	o:depends({ protocol = "ssh" })
end
-- [[ SSH config end ]] --

-- [[ anytls extra ]] --
o = s:option(Value, "anytls_client_metadata", translate("AnyTLS Client Metadata"),
	translate("Left empty by default in Sing-Box 1.14+ to prevent client fingerprint profiling. Fill in only if required by a specific server."))
o:depends({ protocol = "anytls" })

-- [[ naive start ]] --
if has_naive_outbound then
	o = s:option(Value, "naive_insecure_concurrency", translate("Concurrent Tunnels"))
	o.datatype = "uinteger"
	o.placeholder = "0"
	o.default = "0"
	o:depends({ protocol = "naive" })

	o = s:option(Flag, "naive_quic", translate("QUIC"))
	o.default = "0"
	o:depends({ protocol = "naive" })

	o = s:option(ListValue, "naive_congestion_control", translate("Congestion control algorithm"))
	o.default = "bbr"
	o:value("bbr", translate("BBR"))
	o:value("bbr2", translate("BBRv2"))
	o:value("cubic", translate("CUBIC"))
	o:value("reno", translate("New Reno"))
	o:depends({ naive_quic = "1" })
end
-- [[ naive end ]] --

o = s:option(Flag, "tls", translate("TLS"))
o.default = "0"
o:depends({ protocol = "vmess" })
o:depends({ protocol = "vless" })
o:depends({ protocol = "http" })
o:depends({ protocol = "trojan" })
o:depends({ protocol = "shadowsocks" })
o:depends({ protocol = "anytls" })
if is_sb_extended and singbox_tags:find("with_sudoku") then
	o:depends({ protocol = "sudoku", sudoku_http_mask = true })
end

o = s:option(ListValue, "alpn", translate("ALPN"))
o.default = "default"
o:value("default", translate("Default"))
o:value("h3")
o:value("h2")
o:value("h3,h2")
o:value("http/1.1")
o:value("h2,http/1.1")
o:value("h3,h2,http/1.1")
o:depends({ tls = true, reality = false })
if singbox_tags:find("with_quic") and is_legacy_hy1 then o:depends({ protocol = "hysteria" }) end
if singbox_tags:find("with_quic") then o:depends({ protocol = "hysteria2" }) end
if is_sb_extended and singbox_tags:find("with_trusttunnel") then o:depends({ protocol = "trusttunnel" }) end

o = s:option(Flag, "tls_disable_sni", translate("Disable SNI"), translate("Do not send server name in ClientHello."))
o.default = "0"
o:depends({ tls = true })
if singbox_tags:find("with_quic") and is_legacy_hy1 then o:depends({ protocol = "hysteria" }) end
if singbox_tags:find("with_quic") then
	o:depends({ protocol = "tuic" })
	o:depends({ protocol = "hysteria2" })
end
if has_upstream_masque then o:depends({ protocol = "masque" }) end
if is_sb_extended and singbox_tags:find("with_trusttunnel") then o:depends({ protocol = "trusttunnel" }) end

o = s:option(Value, "tls_serverName", "SNI " .. translate("Domain"))
o:depends({ tls = true })
if singbox_tags:find("with_quic") and is_legacy_hy1 then o:depends({ protocol = "hysteria" }) end
if singbox_tags:find("with_quic") then
	o:depends({ protocol = "tuic" })
	o:depends({ protocol = "hysteria2" })
end
if has_naive_outbound then o:depends({ protocol = "naive" }) end
if has_extended_masque or has_upstream_masque then o:depends({ protocol = "masque" }) end
if is_sb_extended and singbox_tags:find("with_trusttunnel") then o:depends({ protocol = "trusttunnel" }) end
o.description = string.format("<a href='javascript:void(0)' onclick='javascript:fetchCertDomain(this)'>%s</a>", "→ " .. translate("Sniff Server Certificate Domain (CN/SAN)"))

o = s:option(Flag, "tls_allowInsecure", translate("allowInsecure"), translate("Whether unsafe connections are allowed. When checked, Certificate validation will be skipped."))
o.default = "0"
o:depends({ tls = true, reality = false })
if singbox_tags:find("with_quic") and is_legacy_hy1 then o:depends({ protocol = "hysteria" }) end
if singbox_tags:find("with_quic") then
	o:depends({ protocol = "tuic" })
	o:depends({ protocol = "hysteria2" })
end
if has_extended_masque or has_upstream_masque then o:depends({ protocol = "masque" }) end
if is_sb_extended and singbox_tags:find("with_trusttunnel") then o:depends({ protocol = "trusttunnel" }) end

o = s:option(Value, "tls_pubkeySHA256", translate("TLS Public Key Fingerprint (SPKI SHA256)"),
	translate("Pins the server certificate public key SHA-256 hash (Base64 or Hex). Natively supported in Sing-Box 1.14+.") .. " " ..
	string.format("<a href='javascript:void(0)' onclick='javascript:fetchCertSpki(this)'>%s</a>", "→ " .. translate("Fetch Manually")))
o:depends({ tls = true, reality = false })
if singbox_tags:find("with_quic") and is_legacy_hy1 then o:depends({ protocol = "hysteria" }) end
if singbox_tags:find("with_quic") then
	o:depends({ protocol = "tuic" })
	o:depends({ protocol = "hysteria2" })
end
if has_upstream_masque then o:depends({ protocol = "masque" }) end
if is_sb_extended and singbox_tags:find("with_trusttunnel") then o:depends({ protocol = "trusttunnel" }) end

o = s:option(Value, "tls_pinSHA256", translate("TLS Chain Fingerprint (SHA256)"))
o:depends({ tls = true, reality = false })
if singbox_tags:find("with_quic") and is_legacy_hy1 then o:depends({ protocol = "hysteria" }) end
if singbox_tags:find("with_quic") then
	o:depends({ protocol = "tuic" })
	o:depends({ protocol = "hysteria2" })
end
if has_upstream_masque then o:depends({ protocol = "masque" }) end
o.description = translate("Once set, connects only when the server’s chain fingerprint matches.") ..
		string.format("<a href='javascript:void(0)' onclick='javascript:fetchCertSha256(this)'>%s</a>", "→ " .. translate("Fetch Manually")) ..
		((not version_ge_1_15_0) and ("<br><span class='pw-text-warn'>" .. translate("Note: Full certificate SHA256 pinning requires Sing-Box 1.15.0+. On Sing-Box 1.14.x, use TLS Public Key Fingerprint (SPKI SHA256) above instead.") .. "</span>") or "")

o = s:option(Flag, "tls_certificate", translate("TLS Certificate (PEM)"))
o.default = "0"
o:depends({ tls = true, reality = false })
if singbox_tags:find("with_quic") and is_legacy_hy1 then o:depends({ protocol = "hysteria" }) end
if singbox_tags:find("with_quic") then
	o:depends({ protocol = "tuic" })
	o:depends({ protocol = "hysteria2" })
end
if has_naive_outbound then o:depends({ protocol = "naive" }) end
if has_upstream_masque then o:depends({ protocol = "masque" }) end
if is_sb_extended and singbox_tags:find("with_trusttunnel") then o:depends({ protocol = "trusttunnel" }) end

o = s:option(TextValue, "tls_certificate_pem", "　", translate("Full certificate (chain), PEM format."))
o.default = ""
o.rows = 5
o.wrap = "off"
o:depends({ tls_certificate = true })
o.cfgvalue = function(self, section)
	return (m:get(section, "tls_certificate_pem") or ""):gsub("\\n", "\n")
end
o.validate = function(self, value)
	value = api.trim(value):gsub("\r\n", "\n"):gsub("\r", "\n"):gsub("[ \t]*\n[ \t]*", "\n"):gsub("\n+", "\n")
	return value:gsub("\n", "\\n")
end

o = s:option(Value, "cipherSuites", translate("Cipher Suites"), '<a href="https://go.dev/src/crypto/tls/cipher_suites.go#L44" target="_blank">***</a>' .. " " .. translate("Configures the list of supported cipher suites, separated by :"))
o:depends({ tls = true, reality = false })
if has_extended_masque or has_upstream_masque then o:depends({ protocol = "masque" }) end

o = s:option(Flag, "ech", translate("ECH"))
o.default = "0"
o:depends({ tls = true, flow = "", reality = false })
if singbox_tags:find("with_quic") and is_legacy_hy1 then o:depends({ protocol = "hysteria" }) end
if singbox_tags:find("with_quic") then
	o:depends({ protocol = "tuic" })
	o:depends({ protocol = "hysteria2", hysteria2_realms = false })
end
if has_naive_outbound then o:depends({ protocol = "naive" }) end
if has_upstream_masque then o:depends({ protocol = "masque" }) end
if is_sb_extended and singbox_tags:find("with_trusttunnel") then o:depends({ protocol = "trusttunnel" }) end

o = s:option(TextValue, "ech_config", translate("ECH Config"))
o.default = ""
o.rows = 5
o.wrap = "off"
o:depends({ ech = true })
o.cfgvalue = function(self, section)
	return (m:get(section, "ech_config") or ""):gsub("\\n", "\n")
end
o.validate = function(self, value)
	value = api.trim(value):gsub("\r\n", "\n"):gsub("\r", "\n"):gsub("[ \t]*\n[ \t]*", "\n"):gsub("\n+", "\n")
	return value:gsub("\n", "\\n")
end

o = s:option(Value, "ech_query_server_name", translate("ECH Query Domain"), translate("Overrides the domain name used for ECH HTTPS record queries."))
o:depends({ ech = true })

if singbox_tags:find("with_utls") then
	o = s:option(Flag, "utls", translate("uTLS"))
	o.default = "0"
	o:depends({ tls = true })

	o = s:option(ListValue, "fingerprint", translate("Finger Print"))
	o:value("chrome")
	if is_sb_extended then
		o:value("chrome_pq")
		o:value("chrome_pq_psk")
		o:value("chrome_psk")
		o:value("chrome_psk_shuffle")
		o:value("chrome_padding_psk_shuffle")
	end
	o:value("firefox")
	o:value("edge")
	o:value("safari")
	o:value("360")
	o:value("qq")
	o:value("ios")
	o:value("android")
	o:value("random")
	o:value("randomized")
	o.default = "chrome"
	o:depends({ utls = true })
	o:depends({ reality = true })

	-- [[ REALITY部分 ]] --
	o = s:option(Flag, "reality", translate("REALITY"))
	o.default = "0"
	o:depends({ protocol = "vless", tls = true })
	o:depends({ protocol = "vmess", tls = true })
	o:depends({ protocol = "trojan", tls = true })
	o:depends({ protocol = "anytls", tls = true })
	o:depends({ protocol = "http", tls = true })

	o = s:option(Value, "reality_publicKey", translate("Public Key"))
	o:depends({ reality = true })

	o = s:option(Value, "reality_shortId", translate("Short Id"))
	o:depends({ reality = true })

	if is_sb_extended then
		o = s:option(Flag, "reality_pq", "REALITY X25519MLKEM768",
			translate("Enable hybrid post-quantum key exchange (X25519MLKEM768) for REALITY servers."))
		o.default = "1"
		o:depends({ reality = true })
	end
end

o = s:option(ListValue, "transport", translate("Transport"))
o:value("tcp", "TCP")
if is_sb_extended then
	o:value("xhttp", "XHTTP")
	o:value("mkcp", "mKCP")
end
o:value("http", "HTTP")
o:value("ws", "WebSocket")
o:value("httpupgrade", "HTTPUpgrade")
if singbox_tags:find("with_quic") then
	o:value("quic", "QUIC")
end
if singbox_tags:find("with_grpc") then
	o:value("grpc", "gRPC")
else o:value("grpc", "gRPC-lite")
end
o:depends({ protocol = "vmess" })
o:depends({ protocol = "vless" })
o:depends({ protocol = "shadowsocks" })
o:depends({ protocol = "trojan" })

if singbox_tags:find("with_wireguard") then
	o = s:option(Value, "wireguard_public_key", translate("Public Key"))
	o:depends({ protocol = "wireguard" })

	o = s:option(Value, "wireguard_secret_key", translate("Private Key"))
	o.password = true
	o:depends({ protocol = "wireguard" })

	o = s:option(Value, "wireguard_preSharedKey", translate("Pre shared key"))
	o.password = true
	o:depends({ protocol = "wireguard" })

	o = s:option(DynamicList, "wireguard_local_address", translate("Local Address"))
	o:depends({ protocol = "wireguard" })

	o = s:option(Value, "wireguard_mtu", translate("MTU"))
	o.default = "1420"
	o:depends({ protocol = "wireguard" })

	if not is_sb_extended then
		o = s:option(Value, "wireguard_reserved", translate("Reserved"), translate("Decimal numbers separated by \",\" or Base64-encoded strings."))
		o:depends({ protocol = "wireguard" })
	end

	o = s:option(Value, "wireguard_keepAlive", translate("Keep Alive"))
	o.default = "0"
	o:depends({ protocol = "wireguard" })
	if is_sb_extended then o:depends({ protocol = "warp" }) end

	if is_sb_extended then
		o = s:option(Flag, "wireguard_amnezia", translate("AmneziaWG Obfuscation"),
			translate("Enable AmneziaWG v1.5/v2 packet padding and header obfuscation to defeat WireGuard protocol fingerprinting."))
		o.default = "0"
		o:depends({ protocol = "wireguard" })

		o = s:option(Value, "amnezia_jc", "Amnezia JC (Junk Packet Count)")
		o.datatype = "uinteger"
		o.placeholder = "4"
		o:depends({ protocol = "wireguard", wireguard_amnezia = true })
		o:depends({ protocol = "warp", warp_amnezia = true })

		o = s:option(Value, "amnezia_jmin", "Amnezia JMin (Min Junk Size)")
		o.datatype = "uinteger"
		o.placeholder = "40"
		o:depends({ protocol = "wireguard", wireguard_amnezia = true })
		o:depends({ protocol = "warp", warp_amnezia = true })

		o = s:option(Value, "amnezia_jmax", "Amnezia JMax (Max Junk Size)")
		o.datatype = "uinteger"
		o.placeholder = "70"
		o:depends({ protocol = "wireguard", wireguard_amnezia = true })
		o:depends({ protocol = "warp", warp_amnezia = true })

		for _, sp in ipairs({ { "s1", "S1" }, { "s2", "S2" }, { "s3", "S3" }, { "s4", "S4" } }) do
			o = s:option(Value, "amnezia_" .. sp[1], "Amnezia " .. sp[2] .. " (Header Padding)")
			o.datatype = "uinteger"
			o:depends({ protocol = "wireguard", wireguard_amnezia = true })
		end
		for _, hp in ipairs({ { "h1", "H1" }, { "h2", "H2" }, { "h3", "H3" }, { "h4", "H4" } }) do
			o = s:option(Value, "amnezia_" .. hp[1], "Amnezia " .. hp[2] .. " (Magic Header / Range)")
			o.placeholder = "e.g. 123456 or 100000-200000"
			o:depends({ protocol = "wireguard", wireguard_amnezia = true })
		end
		o = s:option(Value, "amnezia_i1", "Amnezia I1 (CPS Signature Packet)")
		o:depends({ protocol = "wireguard", wireguard_amnezia = true })
		o:depends({ protocol = "warp", warp_amnezia = true })
	end
end

-- [[ TCP部分（模拟） ]]--
o = s:option(ListValue, "tcp_guise", translate("Camouflage Type"))
o:value("none", "none")
o:value("http", "http")
o:depends({ transport = "tcp" })

o = s:option(DynamicList, "tcp_guise_http_host", translate("HTTP Host"))
o:depends({ tcp_guise = "http" })

o = s:option(DynamicList, "tcp_guise_http_path", translate("HTTP Path"))
o.placeholder = "/"
o:depends({ tcp_guise = "http" })

-- [[ HTTP部分 ]]--
o = s:option(DynamicList, "http_host", translate("HTTP Host"))
o:depends({ transport = "http" })

o = s:option(Value, "http_path", translate("HTTP Path"))
o.placeholder = "/"
o:depends({ transport = "http" })

o = s:option(Flag, "http_h2_health_check", translate("Health check"))
o:depends({ tls = true, transport = "http" })

o = s:option(Value, "http_h2_read_idle_timeout", translate("Idle timeout"))
o.default = "15"
o:depends({ http_h2_health_check = true })

o = s:option(Value, "http_h2_health_check_timeout", translate("Health check timeout"))
o.default = "15"
o:depends({ http_h2_health_check = true })

-- [[ WebSocket部分 ]]--
o = s:option(Value, "ws_host", translate("WebSocket Host"))
o:depends({ transport = "ws" })

o = s:option(Value, "ws_path", translate("WebSocket Path"))
o.placeholder = "/"
o:depends({ transport = "ws" })

-- [[ HTTPUpgrade部分 ]]--
o = s:option(Value, "httpupgrade_host", translate("HTTPUpgrade Host"))
o:depends({ transport = "httpupgrade" })

o = s:option(Value, "httpupgrade_path", translate("HTTPUpgrade Path"))
o.placeholder = "/"
o:depends({ transport = "httpupgrade" })

-- [[ gRPC部分 ]]--
o = s:option(Value, "grpc_serviceName", "ServiceName")
o:depends({ transport = "grpc" })

o = s:option(Flag, "grpc_health_check", translate("Health check"))
o:depends({ transport = "grpc" })

o = s:option(Value, "grpc_idle_timeout", translate("Idle timeout"))
o.default = "15"
o:depends({ grpc_health_check = true })

o = s:option(Value, "grpc_health_check_timeout", translate("Health check timeout"))
o.default = "15"
o:depends({ grpc_health_check = true })

o = s:option(Flag, "grpc_permit_without_stream", translate("Permit without stream"))
o.default = "0"
o:depends({ grpc_health_check = true })

-- [[ XHTTP部分 (sing-box-extended) ]]--
o = s:option(ListValue, "xhttp_mode", "XHTTP " .. translate("Mode"))
o:depends({ transport = "xhttp" })
o.default = "auto"
o:value("auto")
o:value("packet-up")
o:value("stream-up")
o:value("stream-one")

o = s:option(Value, "xhttp_host", translate("XHTTP Host"))
o:depends({ transport = "xhttp" })

o = s:option(Value, "xhttp_path", translate("XHTTP Path"))
o.placeholder = "/"
o:depends({ transport = "xhttp" })

o = s:option(Flag, "use_xhttp_extra", translate("XHTTP Extra"))
o.default = "0"
o:depends({ transport = "xhttp" })

o = s:option(TextValue, "xhttp_extra", "　", translate("An XHttpObject in JSON format, used for sharing."))
o:depends({ use_xhttp_extra = true })
o.rows = 10
o.wrap = "off"
o.datatype = "json"
local _xhttp_extra_validate = o.validate
o.validate = function(self, value)
	value = api.trim(value or ""):gsub("\r\n", "\n"):gsub("^[ \t]*\n", ""):gsub("\n[ \t]*$", ""):gsub("\n[ \t]*\n", "\n")
	local v = _xhttp_extra_validate(self, value)
	if v then return v end
	return nil, "XHTTP Extra " .. translate("Must be JSON text!")
end
o.cfgvalue = function(self, section)
	local raw = m:get(section, "xhttp_extra")
	if raw then
		return api.base64Decode(raw)
	end
end
o.write = function(self, section, value)
	m:set(section, "xhttp_extra", api.base64Encode(value) or "")
	local ok, data = pcall(api.jsonc.parse, value)
	if ok and type(data) == "table" then
		local ex = data.extra or data.Extra or data
		local dl = type(ex) == "table" and (ex.download or ex.downloadSettings or ex.DownloadSettings) or nil
		local address = type(dl) == "table" and (dl.server or dl.address or dl.Address) or nil
		if type(address) == "string" and address ~= "" then
			address = address:gsub("^%[", ""):gsub("%]$", "")
			m:set(section, "download_address", address)
		else
			m:del(section, "download_address")
		end
	else
		m:del(section, "download_address")
	end
end
o.remove = function(self, section)
	m:del(section, "xhttp_extra")
	m:del(section, "download_address")
end

-- [[ mKCP部分 (sing-box-extended) ]]--
o = s:option(ListValue, "mkcp_guise", translate("Camouflage Type"), translate('<br />none: default, no masquerade, data sent is packets with no characteristics.<br />srtp: disguised as an SRTP packet, it will be recognized as video call data (such as FaceTime).<br />utp: packets disguised as uTP will be recognized as bittorrent downloaded data.<br />wechat-video: packets disguised as WeChat video calls.<br />dtls: disguised as DTLS 1.2 packet.<br />wireguard: disguised as a WireGuard packet. (not really WireGuard protocol)'))
for _, t in ipairs(header_type_list) do o:value(t) end
o:depends({ transport = "mkcp" })

o = s:option(Value, "mkcp_mtu", translate("KCP MTU"))
o.datatype = "uinteger"
o.default = "1350"
o:depends({ transport = "mkcp" })

o = s:option(Value, "mkcp_seed", translate("KCP Seed"))
o:depends({ transport = "mkcp" })

-- [[ User-Agent ]]--
o = s:option(Value, "user_agent", translate("User-Agent"))
o.default = ""
o:value("", translate("default"))
o:value("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36", "Chrome")
o:value("Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:133.0) Gecko/20100101 Firefox/133.0", "Firefox")
o:value("Mozilla/5.0 (Macintosh; Intel Mac OS X 14_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.1 Safari/605.1.15", "Safari")
o:value("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36 Edg/131.0.0.0", "Edge")
o:value("Go-http-client/1.1", "golang")
o:value("curl/7.68.0", "curl")
o:depends({ tcp_guise = "http" })
o:depends({ transport = "http" })
o:depends({ transport = "ws" })
o:depends({ transport = "httpupgrade" })
if is_sb_extended then o:depends({ transport = "xhttp" }) end
if has_naive_outbound then o:depends({ protocol = "naive" }) end
if has_upstream_masque then o:depends({ protocol = "masque" }) end

-- [[ Mux ]]--
o = s:option(Flag, "mux", translate("Multiplex") .. " (Mux)")
o.validate = function(self, value, section)
	if tostring(value) == "1" then
		local p_fld = s.fields["protocol"]
		local f_fld = s.fields["flow"]
		local cur_p = (p_fld and p_fld:formvalue(section)) or m:get(section, "protocol") or ""
		local cur_f = (f_fld and f_fld:formvalue(section)) or m:get(section, "flow") or ""
		if cur_p == "vless" and tostring(cur_f):lower():find("^xtls") then
			return nil, translate("VLESS XTLS-Vision cannot be combined with Multiplex (Mux); disable Mux or clear Flow.")
		end
	end
	return value
end
o.rmempty = false
o:depends({ protocol = "vmess" })
o:depends({ protocol = "vless", flow = "" })
o:depends({ protocol = "shadowsocks", uot = "" })
o:depends({ protocol = "trojan" })

o = s:option(ListValue, "mux_type", translate("Mux protocol"))
o:value("smux")
o:value("yamux")
o:value("h2mux")
if is_sb_extended then
	o:value("rmux")
end
o:depends({ mux = true })

o = s:option(Value, "mux_concurrency", translate("Mux concurrency"))
o.default = "4"
o:depends({ mux = true, tcpbrutal = false })

o = s:option(Flag, "mux_padding", translate("Padding"))
o.default = "0"
o:depends({ mux = true })

-- [[ TCP Brutal ]]--
o = s:option(Flag, "tcpbrutal", translate("TCP Brutal"))
o.default = "0"
o:depends({ mux = true })

o = s:option(Value, "tcpbrutal_up_mbps", translate("Max upload Mbps"))
o.default = "10"
o:depends({ tcpbrutal = true })

o = s:option(Value, "tcpbrutal_down_mbps", translate("Max download Mbps"))
o.default = "50"
o:depends({ tcpbrutal = true })

o = s:option(Flag, "shadowtls", "ShadowTLS")
o.default = "0"
o:depends({ protocol = "vmess", tls = false })
o:depends({ protocol = "shadowsocks", tls = false })

o = s:option(ListValue, "shadowtls_version", "ShadowTLS " .. translate("Version"))
o.default = "1"
o:value("1", "ShadowTLS v1")
o:value("2", "ShadowTLS v2")
o:value("3", "ShadowTLS v3")
o:depends({ shadowtls = true })

o = s:option(Value, "shadowtls_password", "ShadowTLS " .. translate("Password"))
o.password = true
o:depends({ shadowtls = true, shadowtls_version = "2" })
o:depends({ shadowtls = true, shadowtls_version = "3" })

o = s:option(Value, "shadowtls_serverName", "ShadowTLS " .. translate("Domain"))
o:depends({ shadowtls = true })

if singbox_tags:find("with_utls") then
	o = s:option(Flag, "shadowtls_utls", "ShadowTLS " .. translate("uTLS"))
	o.default = "0"
	o:depends({ shadowtls = true })

	o = s:option(ListValue, "shadowtls_fingerprint", "ShadowTLS " .. translate("Finger Print"))
	o:value("chrome")
	if is_sb_extended then
		o:value("chrome_pq")
		o:value("chrome_pq_psk")
		o:value("chrome_psk")
		o:value("chrome_psk_shuffle")
		o:value("chrome_padding_psk_shuffle")
	end
	o:value("firefox")
	o:value("edge")
	o:value("safari")
	o:value("360")
	o:value("qq")
	o:value("ios")
	o:value("android")
	o:value("random")
	o:value("randomized")
	o.default = "chrome"
	o:depends({ shadowtls = true, shadowtls_utls = true })
end

-- [[ SIP003 plugin ]]--
o = s:option(Flag, "plugin_enabled", translate("plugin"))
o.default = "0"
o:depends({ protocol = "shadowsocks" })

o = s:option(ListValue, "plugin", "SIP003 " .. translate("plugin"))
o.default = "obfs-local"
o:depends({ plugin_enabled = true })
o:value("obfs-local")
o:value("v2ray-plugin")

o = s:option(Value, "plugin_opts", translate("opts"))
o:depends({ plugin_enabled = true })

o = s:option(ListValue, "domain_resolver", translate("Domain DNS Resolve"))
o.description = translate("If the node address is a domain name, this DNS will be used for resolution.") .. "<br>" .. string.format('<span class="pw-text-warn">%s</span>',
		translate("Note: For node-specific DNS only. Keep Auto to avoid extra overhead."))
o:value("", translate("Auto"))
o:value("tcp", "TCP")
o:value("udp", "UDP")
o:value("https", "DoH")

o = s:option(Value, "domain_resolver_dns", "DNS")
o.datatype = "or(ipaddr,ipaddrport)"
o:value("114.114.114.114")
o:value("223.5.5.5:53")
o.default = o.keylist[1]
o:depends({ domain_resolver = "tcp" })
o:depends({ domain_resolver = "udp" })

o = s:option(Value, "domain_resolver_dns_https", "DNS")
o:value("https://120.53.53.53/dns-query", "DNSPod")
o:value("https://223.5.5.5/dns-query", "AliDNS")
o.default = o.keylist[1]
o:depends({ domain_resolver = "https" })

o = s:option(Flag, "tcp_fast_open", "TCP " .. translate("Fast Open"))
o.default = "0"

o = s:option(ListValue, "domain_strategy", translate("Domain Strategy"), translate("If is domain name, The requested domain name will be resolved to IP before connect."))
o.default = ""
o:value("", translate("Auto"))
o:value("prefer_ipv4", translate("Prefer IPv4"))
o:value("prefer_ipv6", translate("Prefer IPv6"))
o:value("ipv4_only", translate("IPv4 Only"))
o:value("ipv6_only", translate("IPv6 Only"))


local protocols = s.fields["protocol"].keylist
if #protocols > 0 then
	for i, v in ipairs(protocols) do
		if not v:find("^_") then
			local depends_condition = { protocol = v }
			if v == "hysteria2" then
				depends_condition["hysteria2_realms"] = false
			end
			s.fields["address"]:depends(depends_condition)
			s.fields["port"]:depends(depends_condition)
			s.fields["domain_resolver"]:depends(depends_condition)
			s.fields["domain_strategy"]:depends(depends_condition)
			if v ~= "hysteria" and v ~= "hysteria2" and v ~= "tuic" and v ~= "wireguard" and v ~= "warp" and v ~= "masque" then
				s.fields["tcp_fast_open"]:depends(depends_condition)
			end
		end
	end
end
end
-- [[ Normal single node End ]]

if true then
	o = s:option(ListValue, "chain_proxy", translate("Chain Proxy"),
		translate("Preproxy Unblocker routes through a front relay to reach this node; Landing Shield routes through this node first and exits via a landing shield (such as residential IP or WARP)."))
	o:value("", translate("Close(Not use)"))
	if not (load_iface_options or load_urltest_options or load_custom_json_options) then
		-- Special node cannot be use pre-proxy.
		o:value("1", translate("Preproxy Node"))
		o:value("3", translate("Outbound Interface"))
	end
	o:value("2", translate("Landing Node"))
	if is_sb_extended and singbox_tags:find("with_wireguard") then
		o:value("warp", translate("Cloudflare WARP Clean Exit (Zero-Config Anti-Redirect)"))
	end

	o1 = s:option(ListValue, "preproxy_node", translate("Preproxy Node"), translate("Only support a layer of proxy."))
	o1:depends({ chain_proxy = "1", hysteria2_realms = false })
	o1.template = m:template_path("/cbi/nodes_listvalue")
	o1.group = {}
	o1.validate = function(self, value, section)
		local cp_val = s.fields["chain_proxy"] and s.fields["chain_proxy"]:formvalue(section) or m:get(section, "chain_proxy") or ""
		if cp_val == "1" then
			if value and value ~= "" and (value == section or (api.has_node_cycle and api.has_node_cycle(section, { chain_proxy = "1", preproxy_node = value }))) then
				return nil, translate("Circular node reference detected in Chain Proxy / URLTest group.")
			end
			local ok_c, cerr = api.validate_chain_proxy(section, "1", value)
			if not ok_c then return nil, cerr end
		end
		return value
	end

	o3 = s:option(Value, "outbound_iface", translate("Outbound Interface"))
	o3:depends({ chain_proxy = "3" })
	o3:value("", translate("All"))
	for _, d in ipairs(netdev_list) do
		o3:value(d.name, d.label)
	end

	o2 = s:option(ListValue, "to_node", translate("Landing Node"), translate("Only support a layer of proxy."))
	o2:depends({ chain_proxy = "2", hysteria2_realms = false })
	o2.template = m:template_path("/cbi/nodes_listvalue")
	o2.group = {}
	o2.validate = function(self, value, section)
		local cp_val = s.fields["chain_proxy"] and s.fields["chain_proxy"]:formvalue(section) or m:get(section, "chain_proxy") or ""
		if cp_val == "2" then
			if value and value ~= "" and (value == section or (api.has_node_cycle and api.has_node_cycle(section, { chain_proxy = "2", to_node = value }))) then
				return nil, translate("Circular node reference detected in Chain Proxy / URLTest group.")
			end
			local ok_c, cerr = api.validate_chain_proxy(section, "2", value)
			if not ok_c then return nil, cerr end
		end
		return value
	end

	for k1, v1 in pairs(node_list) do
		if k1 ~= "shunt_list" and k1 ~= "iface_list" then
			for i, v in ipairs(v1) do
				if v.id ~= s.section then
					o1:value(v.id, v.remark)
					o1.group[#o1.group+1] = (v.group and v.group ~= "") and v.group or translate("default")
					if k1 == "normal_list" then
						-- Landing Node not support use special node.
						o2:value(v.id, v.remark)
						o2.group[#o2.group+1] = (v.group and v.group ~= "") and v.group or translate("default")
					end
				end
			end
		end
	end

	local o_ctrack = s:option(DummyValue, "_chain_visual_track", translate("Traffic Path Preview"))
	o_ctrack:depends({ chain_proxy = "1" })
	o_ctrack:depends({ chain_proxy = "2" })
	o_ctrack:depends({ chain_proxy = "warp" })
	o_ctrack:depends({ chain_proxy = "3" })
	o_ctrack.rawhtml = true
	o_ctrack.cfgvalue = function(self, section)
		return string.format([[
			<div id="pw_cbi_chain_track" style="display:flex;flex-wrap:wrap;align-items:center;gap:7px;padding:9px 12px;border-radius:8px;border:1px solid var(--pw-sub-border,rgba(127,127,127,0.24));background:var(--pw-sub-surface,rgba(127,127,127,0.05));font-size:12px;"></div>
			<script type="text/javascript">
			(function() {
				function esc(s) {
					return String(s == null ? "" : s).replace(/[&<>"']/g, function(c) {
						return ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c];
					});
				}
				function selText(sel) {
					if (!sel || sel.selectedIndex < 0) return "";
					return sel.options[sel.selectedIndex].text || sel.value || "";
				}
				function renderTrack() {
					var box = document.getElementById("pw_cbi_chain_track");
					if (!box) return;
					var cpEl = document.querySelector('select[name$="chain_proxy"]');
					var rmkEl = document.querySelector('input[name$=".remarks"], input[name$="singbox_remarks"]');
					var preEl = document.querySelector('select[name$="preproxy_node"]');
					var toEl = document.querySelector('select[name$="to_node"]');
					var ifEl = document.querySelector('select[name$="outbound_iface"], input[name$="outbound_iface"]');
					var mode = cpEl ? cpEl.value : "";
					var selfName = (rmkEl && rmkEl.value.trim()) ? rmkEl.value.trim() : %q;
					var lanChip = '<span class="pw-pill pw-pill-slate">🏠 ' + %q + '</span>';
					var arrow = '<span style="opacity:0.65;font-weight:700;">➔</span>';
					if (mode === "1") {
						var preName = selText(preEl) || %q;
						box.innerHTML = lanChip + arrow
							+ '<span class="pw-pill pw-pill-amber">🟧 ' + %q + ': <b>' + esc(preName) + '</b></span>' + arrow
							+ '<span class="pw-pill pw-pill-green">🟩 ' + esc(selfName) + ' · ★ ' + %q + '</span>';
					} else if (mode === "2") {
						var toName = selText(toEl) || %q;
						box.innerHTML = lanChip + arrow
							+ '<span class="pw-pill pw-pill-blue">🟦 ' + esc(selfName) + '</span>' + arrow
							+ '<span class="pw-pill pw-pill-green">🛡 ' + %q + ': <b>' + esc(toName) + '</b> · ★ ' + %q + '</span>';
					} else if (mode === "warp") {
						box.innerHTML = lanChip + arrow
							+ '<span class="pw-pill pw-pill-blue">🟦 ' + esc(selfName) + '</span>' + arrow
							+ '<span class="pw-pill pw-pill-green">☁ Cloudflare WARP · ★ ' + %q + '</span>';
					} else if (mode === "3") {
						var ifName = (ifEl && (ifEl.tagName === "SELECT" ? selText(ifEl) : ifEl.value)) || "WAN";
						box.innerHTML = lanChip + arrow
							+ '<span class="pw-pill pw-pill-slate">🔌 ' + esc(ifName) + '</span>' + arrow
							+ '<span class="pw-pill pw-pill-green">🟩 ' + esc(selfName) + ' · ★ ' + %q + '</span>';
					} else {
						box.innerHTML = "";
					}
				}
				document.addEventListener("DOMContentLoaded", function() {
					setTimeout(renderTrack, 80);
					document.addEventListener("change", function(e) {
						var nm = (e.target && e.target.name) || "";
						if (nm.indexOf("chain_proxy") !== -1 || nm.indexOf("preproxy_node") !== -1 || nm.indexOf("to_node") !== -1 || nm.indexOf("outbound_iface") !== -1) renderTrack();
					});
					document.addEventListener("input", function(e) {
						var nm = (e.target && e.target.name) || "";
						if (nm.indexOf("remarks") !== -1 || nm.indexOf("outbound_iface") !== -1) renderTrack();
					});
				});
			})();
			</script>
		]],
		translate("This Node"),
		translate("LAN Devices"),
		translate("Select Hop"),
		translate("Front Unblocker"),
		translate("Final Exit IP"),
		translate("Select Hop"),
		translate("Landing Shield"),
		translate("Final Exit IP"),
		translate("Final Exit IP"),
		translate("Final Exit IP"))
	end
end

api.type_cbi_section(s1, s)
