local api = require "luci.kwall.api"
api.set_default_cbi()

local t, s_server, s_user, e
local m = Map(api.s_config, translate("Server-Side"))

t = m:section(NamedSection, "global", "global", translate("Server-Side"),
	(api.get_singbox_version_alert_html() or "") ..
	string.format(
		'<div style="display:flex;flex-wrap:wrap;gap:8px;"><input type="button" class="btn cbi-button cbi-button-neutral" onclick="location.href=\'%s\'" value="← %s" /><input type="button" class="btn cbi-button cbi-button-neutral" onclick="location.href=\'%s\'" value="%s" /></div>',
		api.url("settings"), translate("Back to Client Settings"),
		api.url("other") .. "?tab=maintain", translate("System & Maintain")))
t.anonymous = true
t.addremove = false

local orig_srv_enable = m:get("global", "enable") or "0"
e = t:option(Flag, "enable", translate("Enable"))
e.rmempty = false
e.write = function(self, section, value)
	local nv = (tostring(value or "0") == "1") and "1" or "0"
	Flag.write(self, section, nv)
	if nv ~= orig_srv_enable then
		self.map.pw_menu_changed = true
	end
end

e = t:option(Value, "start_delay", translate("Delay Start"),
	translate("Server instances listen on local sockets immediately without waiting for WAN dial-up (keep 0s for instant recovery after reboot; add delay only if certificates reside on slow external USB storage)."))
e:value("0", "0 (" .. translate("Immediate") .. " · " .. translate("Recommended") .. ")")
e:value("3", "3")
e:value("5", "5")
e:value("15", "15")
e:value("30", "30")
e.default = "0"
e.placeholder = "0"
e.datatype = "range(0,600)"
e.rmempty = true


s_server = m:section(TypedSection, "server", translate("Servers Manager"))
s_server.anonymous = true
s_server.addremove = true
s_server.sortable = true
s_server.template = "cbi/tblsection"
s_server.extedit = api.url("server_config", "%s")
function s_server.create(self, section)
	local uid = "srv_new_" .. api.gen_random_char(6)
	luci.http.redirect(self.extedit:format(uid))
end
function s_server.remove(self, section)
	return TypedSection.remove(self, section)
end

e = s_server:option(Flag, "enable", translate("Enable"))
e.rmempty = false

e = s_server:option(DummyValue, "status", translate("Status"))
e.rawhtml = true
e.cfgvalue = function(t, n)
	return string.format('<span class="_servers_status pw-pill pw-pill-slate">%s</span>', translate("Collecting data..."))
end

e = s_server:option(DummyValue, "remarks", translate("Remarks"))
e.width = "15%"

e = s_server:option(DummyValue, "type", translate("Type"))
e.width = "20%"
e.cfgvalue = function(t, n)
	local str = ""
	local type = m:get(n, "type") or ""
	if type == "sing-box" then
		local protocol = m:get(n, "protocol") or ""
		local custom = m:get(n, "custom") or "0"
		if custom == "1" then
			protocol = translate("Custom Config")
		elseif protocol == "vmess" then
			protocol = "VMess"
		elseif protocol == "vless" then
			protocol = "VLESS"
		elseif protocol == "shadowsocks" then
			protocol = "SS"
		elseif protocol == "wireguard" then
			protocol = "WG"
		elseif protocol == "hysteria2" then
			protocol = "HY2"
		elseif protocol == "anytls" then
			protocol = "AnyTLS"
		else
			protocol = protocol:gsub("^%l", string.upper)
		end
		return "Sing-Box " .. protocol
	end
	if type ~= "" then
		str = str .. translate(type)
	end
	return str
end

e = s_server:option(DummyValue, "port", translate("Port"))

e = s_server:option(Flag, "log", translate("Log"))
e.default = "0"
e.rmempty = false

m:appendTemplate("/cbi/sortable", {sectiontype = s_server.sectiontype})

m:appendTemplate("/server/server_list_status", {sectiontype = s_server.sectiontype})

s_user = m:section(TypedSection, "user", translate("Users Manager"))
s_user.anonymous = true
s_user.addremove = true
s_user.sortable = true
s_user.template = "cbi/tblsection"
s_user.extedit = api.url("server_user_config", "%s")
s_user.create = function(e, section)
	local uid = "usr_new_" .. api.gen_random_char(6)
	luci.http.redirect(e.extedit:format(uid))
end
s_user.remove = function(self, section)
	local sec = m:get(section) or {}
	if sec[".type"] == self.sectiontype then
		m:foreach("server", function(sv)
			if sv.user and section == sv.user then
				m:del(sv[".name"], "user")
			end
			local raw_users = sv.users
			if raw_users then
				local list = (type(raw_users) == "table") and raw_users or { raw_users }
				local remaining = {}
				local changed = false
				for _, u in ipairs(list) do
					if u == section then
						changed = true
					elseif u and u ~= "" then
						remaining[#remaining + 1] = u
					end
				end
				if changed then
					if #remaining > 0 then
						m:set(sv[".name"], "users", remaining)
					else
						m:del(sv[".name"], "users")
					end
				end
			end
		end)
		return TypedSection.remove(self, section)
	end
end

e = s_user:option(DummyValue, "username", translate("Username"))
e.width = "25%"

e = s_user:option(DummyValue, "password", translate("Password"))
e.width = "25%"
e.cfgvalue = function(self, section)
	local v = m:get(section, "password")
	return (v and v ~= "") and "••••••" or "-"
end

e = s_user:option(DummyValue, "uuid", "UUID")
e.width = "25%"

m:appendTemplate("/cbi/sortable", {sectiontype = s_user.sectiontype})

m:appendTemplate("/server/log")

do
	local dv = t:option(DummyValue, "_pw_server_drawers_host", "")
	dv.template = m:template_path("/cbi/fullwidth_html")
	dv.rawhtml = true
	dv.cfgvalue = function()
		local sb_tags = api.get_singbox_tags and api.get_singbox_tags() or ""
		local has_quic = (sb_tags:find("with_quic", 1, true) ~= nil)
		local has_wg = (sb_tags:find("with_wireguard", 1, true) ~= nil)

		local users_arr = {}
		local user_refs = {}
		m:foreach("server", function(sv)
			local rmk = sv.remarks or sv[".name"]
			local ulist = sv.users
			if type(ulist) == "string" and ulist ~= "" then ulist = { ulist } end
			if type(ulist) == "table" then
				for _, uid in ipairs(ulist) do
					user_refs[uid] = user_refs[uid] or {}
					user_refs[uid][#user_refs[uid] + 1] = rmk
				end
			end
		end)

		m:foreach("user", function(u)
			local uid = u[".name"]
			if uid and uid ~= "" then
				local aips = u.allowed_ips
				local aip_str = ""
				if type(aips) == "table" then
					aip_str = table.concat(aips, ", ")
				elseif type(aips) == "string" then
					aip_str = aips
				end
				users_arr[#users_arr + 1] = {
					id = uid,
					username = tostring(u.username or ""),
					password = tostring(u.password or ""),
					uuid = tostring(u.uuid or ""),
					wg_pub = tostring(u.wireguard_public_key or ""),
					wg_priv = tostring(u.wireguard_private_key or ""),
					wg_psk = tostring(u.wireguard_pre_shared_key or ""),
					allowed_ips = aip_str,
					refs = user_refs[uid] or {},
				}
			end
		end)

		local servers_arr = {}
		m:foreach("server", function(sv)
			local sid = sv[".name"]
			if sid and sid ~= "" then
				local ulist = sv.users
				local clean_u = {}
				if type(ulist) == "table" then
					for _, x in ipairs(ulist) do if x and x ~= "" then clean_u[#clean_u + 1] = tostring(x) end end
				elseif type(ulist) == "string" and ulist ~= "" then
					for x in ulist:gmatch("%S+") do clean_u[#clean_u + 1] = x end
				end
				local proto = tostring(sv.protocol or "mixed"):lower()
				local is_custom = (tostring(sv.custom or "0") == "1")
				local tr = tostring(sv.transport or "tcp"):lower()
				local has_adv = is_custom
					or (tostring(sv.reality or "0") == "1")
					or (tostring(sv.ech or "0") == "1")
					or (tostring(sv.mux or "0") == "1")
					or (tr ~= "" and tr ~= "tcp")
					or (tostring(sv.outbound_node or "") ~= "")
					or (tostring(sv.limit_bandwidth or "") ~= "")
					or (tostring(sv.limit_connections or "") ~= "")
					or (proto == "vless" or proto == "vmess" or proto == "tuic" or proto == "naive" or proto == "wireguard" or proto == "masque")
				servers_arr[#servers_arr + 1] = {
					id = sid,
					enable = (tostring(sv.enable or "1") ~= "0") and "1" or "0",
					remarks = tostring(sv.remarks or sid),
					custom = is_custom and "1" or "0",
					protocol = proto,
					port = tonumber(sv.port) or 10443,
					users = clean_u,
					method = tostring(sv.method or "2022-blake3-aes-128-gcm"),
					ss_password = tostring(sv.ss_password or ""),
					d_protocol = tostring(sv.d_protocol or "tcp,udp"),
					d_address = tostring(sv.d_address or ""),
					d_port = tostring(sv.d_port or ""),
					hy2_bbr = (tostring(sv.hysteria2_ignore_client_bandwidth or "0") == "1") and "1" or "0",
					hy2_up = tostring(sv.hysteria2_up_mbps or ""),
					hy2_down = tostring(sv.hysteria2_down_mbps or ""),
					hy2_obfs_pw = tostring(sv.hysteria2_obfs_password or ""),
					tls = (tostring(sv.tls or "0") == "1") and "1" or "0",
					reality = (tostring(sv.reality or "0") == "1") and "1" or "0",
					tls_use_pem = (tostring(sv.tls_use_pem or "0") == "1") and "1" or "0",
					tls_cert = tostring(sv.tls_certificate or ""):gsub("\\n", "\n"),
					tls_key = tostring(sv.tls_key or ""):gsub("\\n", "\n"),
					tls_cert_file = tostring(sv.tls_certificateFile or ""),
					tls_key_file = tostring(sv.tls_keyFile or ""),
					firewall_allow = (tostring(sv.firewall_allow or "0") == "1") and "1" or "0",
					firewall_allow_src = tostring(sv.firewall_allow_src or "wan"),
					accept_lan = (tostring(sv.accept_lan or "0") == "1") and "1" or "0",
					log = (tostring(sv.log or "0") == "1") and "1" or "0",
					has_log_file = api.fs.access(api.S_TMP_PATH .. "/" .. sid .. ".log") and true or false,
					has_adv = has_adv and true or false,
				}
			end
		end)

		local cfg_json = (api.jsonc.stringify({
			save_user_url = api.url("save_server_user_quick"),
			save_srv_url = api.url("save_server_quick"),
			full_srv_url = api.url("server_config"),
			full_usr_url = api.url("server_user_config"),
			srv_log_url = api.url("server_log"),
			gen_key_url = api.url("gen_crypto_key"),
			srv_enabled = (tostring(m:get("global", "enable") or "0") == "1"),
			has_quic = has_quic,
			has_wg = has_wg,
			base_srv_label = translate("Server"),
			users = users_arr,
			servers = servers_arr,
			i18n = {
				new_usr_title = translate("New Server User"),
				edit_usr_title = translate("Edit Server User"),
				usr_refs = translate("Authorized by Servers"),
				usr_empty_err = translate("Username cannot be empty or contain spaces, colons (:), or control characters."),
				usr_dup_err = translate("This username already exists."),
				uuid_err = translate("Invalid UUID format."),
				usr_created = translate("Server user created."),
				usr_saved = translate("Server user saved."),
				usr_applied = translate("Server user saved and applied."),
				new_srv_title = translate("New Server Instance"),
				edit_srv_title = translate("Edit Server Instance"),
				rmk_empty_err = translate("Remark cannot be empty."),
				port_err = translate("Listen Port is required (1-65535)."),
				port_dup_tpl = translate("Listen Port %s is already used by server instance '%s'."),
				need_user_err = translate("Please select at least one authorized user (or create a new user inline)."),
				user_opt_hint = translate("Optional (leave unchecked for no authentication)"),
				user_req_hint = translate("Required (select at least one user or create one below)"),
				ss_pwd_err = translate("Shadowsocks password/key cannot be empty."),
				ss_16b_err = translate("SS-2022 key must be valid Base64 of 16 bytes."),
				ss_32b_err = translate("SS-2022 key must be valid Base64 of 32 bytes."),
				direct_err = translate("Destination address and valid port (1-65535) are required for Direct forwarding."),
				host_err = translate("Not valid domain name or IP, please re-enter!"),
				wg_key_err = translate("WireGuard key must be a valid 32-byte Base64 string."),
				aip_err = translate("Not valid IP format, please re-enter!"),
				user_no_pwd_tpl = translate("Selected user '%s' has no password configured."),
				req_tip = translate("Required field"),
				pem_err = translate("Certificate and Private key PEM can not be empty!"),
				path_err = translate("Certificate and Private key path can not be empty!"),
				pass_empty_err = translate("Password cannot be empty."),
				gen_fail = translate("Key generation failed"),
				saving = translate("Saving..."),
				next_full = translate("Next: Full Protocol Settings →"),
				save_txt = translate("Save"),
				apply_txt = translate("Save & Apply"),
				srv_created = translate("Server instance created."),
				srv_saved = translate("Server instance saved."),
				srv_applied = translate("Server instance saved and applied."),
				net_err = translate("Network Error"),
				copied = translate("Copied"),
			},
		}) or "{}"):gsub("</", "<\\/")

		local quic_quick_opt = has_quic and '<option value="hysteria2" data-tier="quick">Hysteria2 (QUIC)</option>' or ''
		local quic_full_opts = has_quic and '<option value="tuic" data-tier="full">TUIC v5 (QUIC →)</option><option value="naive" data-tier="full">NaiveProxy (→)</option>' or ''
		local wg_full_opt = has_wg and '<option value="wireguard" data-tier="full">WireGuard (→)</option>' or ''

		local html_parts = {
			'<div id="pw_srv_user_drawer_mask" class="pw-side-drawer-mask" onclick="if(event.target===this)window.pwCloseServerUserDrawer()">',
			'<div class="pw-side-drawer" role="dialog" aria-modal="true" aria-labelledby="pw_sud_title">',
			'<div class="pw-sd-head"><h4 class="pw-sd-title" id="pw_sud_title">' .. api.pcdata(translate("New Server User")) .. '</h4>',
			'<button type="button" class="btn cbi-button cbi-button-neutral" style="margin:0 !important;padding:2px 9px;" onclick="window.pwCloseServerUserDrawer()">✕</button></div>',
			'<div class="pw-sd-body">',
			'<input type="hidden" id="pw_sud_id" value="" />',
			'<div id="pw_sud_refs_bar" style="display:none;flex-wrap:wrap;align-items:center;gap:6px;"></div>',
			'<div class="pw-sd-field"><label for="pw_sud_username">' .. api.pcdata(translate("Username")) .. '</label>',
			'<input id="pw_sud_username" type="text" maxlength="64" class="cbi-input-text" autocomplete="off" spellcheck="false" /></div>',
			'<div class="pw-sd-field"><label for="pw_sud_password">' .. api.pcdata(translate("Password")) .. '</label>',
			'<div style="display:flex;align-items:center;gap:6px;">',
			'<input id="pw_sud_password" type="password" class="cbi-input-text" style="flex:1 1 auto;min-width:0;" autocomplete="new-password" spellcheck="false" />',
			'<button type="button" id="pw_sud_pass_eye" class="btn cbi-button cbi-button-neutral" style="margin:0 !important;padding:0 9px;flex-shrink:0;" onclick="window.pwToggleSrvEye(\'pw_sud_password\',\'pw_sud_pass_eye\')" title="' .. api.pcdata(translate("Show / Hide")) .. '">👁</button>',
			'<button type="button" class="btn cbi-button cbi-button-action" style="margin:0 !important;padding:0 10px;flex-shrink:0;font-size:12px;" onclick="window.pwGenSrvUserRandom(\'pw_sud_password\',\'pw_sud_pass_eye\')">🎲 ' .. api.pcdata(translate("Random")) .. '</button>',
			'</div></div>',
			'<div class="pw-sd-field"><label for="pw_sud_uuid">UUID</label>',
			'<div style="display:flex;align-items:center;gap:6px;">',
			'<input id="pw_sud_uuid" type="text" class="cbi-input-text" style="flex:1 1 auto;min-width:0;font-family:ui-monospace,SFMono-Regular,Menlo,monospace;font-size:12px;" spellcheck="false" />',
			'<button type="button" class="btn cbi-button cbi-button-action" style="margin:0 !important;padding:0 10px;flex-shrink:0;font-size:12px;" onclick="window.pwGenSrvUserUuid()">🎲 ' .. api.pcdata(translate("Generate")) .. '</button>',
			'</div></div>',
			'<details id="pw_sud_wg_details" style="padding:9px 12px;border-radius:8px;border:1px solid var(--pw-sub-border,rgba(127,127,127,0.22));background:var(--pw-sub-surface,rgba(127,127,127,0.04));">',
			'<summary style="cursor:pointer;font-size:12.5px;font-weight:600;user-select:none;">🔐 ' .. api.pcdata(translate("WireGuard Peer Keys (Optional)")) .. '</summary>',
			'<div style="display:flex;flex-direction:column;gap:9px;margin-top:10px;">',
			'<div class="pw-sd-field"><label for="pw_sud_wg_pub" style="display:flex;align-items:center;justify-content:space-between;"><span>WireGuard ' .. api.pcdata(translate("Public Key")) .. '</span>',
			'<button type="button" class="btn cbi-button cbi-button-action" style="margin:0 !important;padding:1px 8px;font-size:11.5px;" onclick="window.pwGenSrvUserWgPair()">⚡ ' .. api.pcdata(translate("Generate Keypair")) .. '</button></label>',
			'<input id="pw_sud_wg_pub" type="text" class="cbi-input-text" style="font-family:ui-monospace,SFMono-Regular,Menlo,monospace;font-size:12px;" spellcheck="false" /></div>',
			'<div class="pw-sd-field"><label for="pw_sud_wg_priv">WireGuard ' .. api.pcdata(translate("Private Key")) .. '</label>',
			'<div style="display:flex;align-items:center;gap:6px;"><input id="pw_sud_wg_priv" type="password" class="cbi-input-text" style="flex:1 1 auto;min-width:0;font-family:ui-monospace,SFMono-Regular,Menlo,monospace;font-size:12px;" spellcheck="false" />',
			'<button type="button" id="pw_sud_wg_priv_eye" class="btn cbi-button cbi-button-neutral" style="margin:0 !important;padding:0 9px;" onclick="window.pwToggleSrvEye(\'pw_sud_wg_priv\',\'pw_sud_wg_priv_eye\')">👁</button></div></div>',
			'<div class="pw-sd-field"><label for="pw_sud_wg_psk">WireGuard ' .. api.pcdata(translate("Pre shared key")) .. '</label>',
			'<div style="display:flex;align-items:center;gap:6px;"><input id="pw_sud_wg_psk" type="password" class="cbi-input-text" style="flex:1 1 auto;min-width:0;font-family:ui-monospace,SFMono-Regular,Menlo,monospace;font-size:12px;" spellcheck="false" />',
			'<button type="button" id="pw_sud_wg_psk_eye" class="btn cbi-button cbi-button-neutral" style="margin:0 !important;padding:0 9px;" onclick="window.pwToggleSrvEye(\'pw_sud_wg_psk\',\'pw_sud_wg_psk_eye\')">👁</button>',
			'<button type="button" class="btn cbi-button cbi-button-action" style="margin:0 !important;padding:0 9px;font-size:12px;" onclick="window.pwGenSrvUserWgPsk()">🎲 ' .. api.pcdata(translate("Generate")) .. '</button></div></div>',
			'<div class="pw-sd-field"><label for="pw_sud_allowed_ips">WireGuard ' .. api.pcdata(translate("Allowed IPs")) .. '</label>',
			'<input id="pw_sud_allowed_ips" type="text" class="cbi-input-text" placeholder="10.7.0.2/32" spellcheck="false" /></div>',
			'</div></details>',
			'<div id="pw_sud_err" style="display:none;padding:8px 10px;border-radius:7px;border:1px solid rgba(220,38,38,0.38);background:rgba(220,38,38,0.09);color:#dc2626;font-size:12px;font-weight:600;line-height:1.45;"></div>',
			'</div>',
			'<div class="pw-sd-foot">',
			'<button type="button" class="btn cbi-button cbi-button-neutral" style="margin:0 !important;" onclick="window.pwCloseServerUserDrawer()">' .. api.pcdata(translate("Cancel")) .. '</button>',
			'<div style="display:flex;align-items:center;gap:8px;flex-wrap:wrap;">',
			'<button type="button" id="pw_sud_btn_save" class="btn cbi-button cbi-button-save" style="margin:0 !important;" onclick="window.pwSaveServerUserDrawer(false)">' .. api.pcdata(translate("Save")) .. '</button>',
			'<button type="button" id="pw_sud_btn_apply" class="btn cbi-button cbi-button-apply" style="margin:0 !important;" onclick="window.pwSaveServerUserDrawer(true)">' .. api.pcdata(translate("Save & Apply")) .. '</button>',
			'</div></div></div></div>',

			-- Server Instance Create & Quick-Edit Side Drawer
			'<div id="pw_srv_inst_drawer_mask" class="pw-side-drawer-mask" onclick="if(event.target===this)window.pwCloseServerDrawer()">',
			'<div class="pw-side-drawer" role="dialog" aria-modal="true" aria-labelledby="pw_svd_title">',
			'<div class="pw-sd-head"><h4 class="pw-sd-title" id="pw_svd_title">' .. api.pcdata(translate("New Server Instance")) .. '</h4>',
			'<button type="button" class="btn cbi-button cbi-button-neutral" style="margin:0 !important;padding:2px 9px;" onclick="window.pwCloseServerDrawer()">✕</button></div>',
			'<div class="pw-sd-body">',
			'<input type="hidden" id="pw_svd_id" value="" />',
			'<div id="pw_svd_pill_bar" style="display:flex;flex-wrap:wrap;align-items:center;justify-content:space-between;gap:6px;"></div>',

			'<div style="display:flex;flex-direction:column;gap:8px;padding:10px 12px;border-radius:8px;border:1px solid var(--pw-sub-border,rgba(127,127,127,0.22));background:var(--pw-sub-surface,rgba(127,127,127,0.04));">',
			'<div style="display:flex;align-items:center;gap:7px;">',
			'<span class="cbi-checkbox"><input id="pw_svd_enable" type="checkbox" class="cbi-input-checkbox" checked="checked" onchange="window.pwSyncServerDrawerUi()" /><label for="pw_svd_enable"></label></span>',
			'<label for="pw_svd_enable" style="font-size:13px;font-weight:600;cursor:pointer;user-select:none;">' .. api.pcdata(translate("Enable")) .. '</label></div>',
			'<div id="pw_svd_auto_main_wrap" style="display:none;flex-direction:column;gap:4px;padding:8px 10px;border-radius:7px;border:1px solid rgba(245,158,11,0.38);background:rgba(245,158,11,0.09);">',
			'<div style="display:flex;align-items:center;gap:7px;">',
			'<span class="cbi-checkbox"><input id="pw_svd_auto_main" type="checkbox" class="cbi-input-checkbox" checked="checked" /><label for="pw_svd_auto_main"></label></span>',
			'<label for="pw_svd_auto_main" style="font-size:12.5px;font-weight:600;cursor:pointer;user-select:none;">' .. api.pcdata(translate("Also Enable Server-Side Main Switch")) .. '</label></div>',
			'<div style="font-size:11.5px;line-height:1.42;opacity:0.84;padding-left:22px;">' .. api.pcdata(translate("Server-Side main switch is currently off. Keep checked to start this server instance immediately upon Save & Apply.")) .. '</div>',
			'</div></div>',

			'<div class="pw-sd-field" id="pw_svd_proto_row"><label for="pw_svd_proto">' .. api.pcdata(translate("Protocol")) .. '</label>',
			'<select id="pw_svd_proto" class="cbi-input-select" onchange="window.pwSyncServerDrawerUi()">',
			'<optgroup label="' .. api.pcdata(translate("One-Step Quick Create (Live Test & Instant Save)")) .. '">',
			'<option value="mixed" data-tier="quick">' .. api.pcdata(translate("Mixed (HTTP + SOCKS5)")) .. '</option>',
			'<option value="socks" data-tier="quick">SOCKS5</option>',
			'<option value="http" data-tier="quick">HTTP / HTTPS</option>',
			'<option value="shadowsocks" data-tier="quick">Shadowsocks / SS-2022</option>',
			quic_quick_opt,
			'<option value="trojan" data-tier="quick">Trojan (TLS)</option>',
			'<option value="anytls" data-tier="quick">AnyTLS</option>',
			'<option value="direct" data-tier="quick">' .. api.pcdata(translate("Direct")) .. ' (TCP/UDP)</option>',
			'</optgroup>',
			'<optgroup label="' .. api.pcdata(translate("Advanced & Composite Protocols (Continue in Full Config)")) .. '">',
			'<option value="vless" data-tier="full">VLESS (Reality / Vision / XHTTP / WS →)</option>',
			'<option value="vmess" data-tier="full">VMess (WS / TCP / HTTPUpgrade →)</option>',
			quic_full_opts,
			wg_full_opt,
			'<option value="custom" data-tier="full">{ } ' .. api.pcdata(translate("Custom Config")) .. ' JSON (→)</option>',
			'</optgroup></select></div>',

			'<div class="pw-sd-grid2">',
			'<div class="pw-sd-field"><label for="pw_svd_remarks">' .. api.pcdata(translate("Remarks")) .. '</label><input id="pw_svd_remarks" type="text" class="cbi-input-text" /></div>',
			'<div class="pw-sd-field" id="pw_svd_port_wrap"><label for="pw_svd_port">' .. api.pcdata(translate("Listen Port")) .. '</label><input id="pw_svd_port" type="number" min="1" max="65535" class="cbi-input-text" oninput="window.pwSyncServerDrawerUi()" /></div>',
			'</div>',

			'<div id="pw_svd_full_handoff_tip" style="display:none;padding:10px 12px;border-radius:8px;border:1px dashed rgba(59,130,246,0.38);background:rgba(59,130,246,0.07);font-size:12px;line-height:1.5;">💡 ' .. api.pcdata(translate("This server protocol includes REALITY keypairs, transport layers, or tunnel subnets. Confirm remarks & port above and click Continue — canceling leaves zero blank config residue.")) .. '</div>',
			'<div id="pw_svd_adv_preserve_tip" style="display:none;padding:8px 11px;border-radius:7px;border:1px solid rgba(59,130,246,0.28);background:rgba(59,130,246,0.06);font-size:11.5px;line-height:1.45;">🛡 ' .. api.pcdata(translate("Advanced transport / REALITY / tunnel fields are configured on this instance and will be preserved intact on quick save.")) .. '</div>',

			-- Quick Fields Container (hidden when Create Tier-B handoff or Custom JSON)
			'<div id="pw_svd_quick_fields" style="display:flex;flex-direction:column;gap:11px;">',

			-- Shadowsocks method & key
			'<div id="pw_svd_ss_box" style="display:none;flex-direction:column;gap:9px;padding:10px 12px;border-radius:8px;border:1px solid var(--pw-sub-border,rgba(127,127,127,0.22));background:var(--pw-sub-surface,rgba(127,127,127,0.04));">',
			'<div class="pw-sd-field"><label for="pw_svd_ss_method">' .. api.pcdata(translate("Encrypt Method")) .. '</label>',
			'<select id="pw_svd_ss_method" class="cbi-input-select" onchange="window.pwSyncServerDrawerUi()"><option value="2022-blake3-aes-128-gcm">2022-blake3-aes-128-gcm</option><option value="2022-blake3-aes-256-gcm">2022-blake3-aes-256-gcm</option><option value="2022-blake3-chacha20-poly1305">2022-blake3-chacha20-poly1305</option><option value="aes-128-gcm">aes-128-gcm</option><option value="aes-192-gcm">aes-192-gcm</option><option value="aes-256-gcm">aes-256-gcm</option><option value="chacha20-ietf-poly1305">chacha20-ietf-poly1305</option><option value="xchacha20-ietf-poly1305">xchacha20-ietf-poly1305</option><option value="none">none</option></select></div>',
			'<div class="pw-sd-field"><label for="pw_svd_ss_pwd">' .. api.pcdata(translate("Password")) .. ' / PSK</label>',
			'<div style="display:flex;align-items:center;gap:6px;"><input id="pw_svd_ss_pwd" type="password" class="cbi-input-text" style="flex:1 1 auto;min-width:0;font-family:ui-monospace,SFMono-Regular,Menlo,monospace;font-size:12px;" autocomplete="new-password" spellcheck="false" />',
			'<button type="button" id="pw_svd_ss_eye" class="btn cbi-button cbi-button-neutral" style="margin:0 !important;padding:0 9px;" onclick="window.pwToggleSrvEye(\'pw_svd_ss_pwd\',\'pw_svd_ss_eye\')">👁</button>',
			'<button type="button" class="btn cbi-button cbi-button-action" style="margin:0 !important;padding:0 10px;font-size:12px;flex-shrink:0;" onclick="window.pwGenSrvSsKey()">🎲 ' .. api.pcdata(translate("Generate")) .. '</button></div></div></div>',

			-- Direct port forwarding
			'<div id="pw_svd_direct_box" style="display:none;flex-direction:column;gap:9px;padding:10px 12px;border-radius:8px;border:1px solid var(--pw-sub-border,rgba(127,127,127,0.22));background:var(--pw-sub-surface,rgba(127,127,127,0.04));">',
			'<div class="pw-sd-field"><label for="pw_svd_d_proto">' .. api.pcdata(translate("Destination protocol")) .. '</label>',
			'<select id="pw_svd_d_proto" class="cbi-input-select"><option value="tcp,udp">TCP + UDP</option><option value="tcp">TCP</option><option value="udp">UDP</option></select></div>',
			'<div class="pw-sd-grid2"><div class="pw-sd-field"><label for="pw_svd_d_addr">' .. api.pcdata(translate("Destination address")) .. '</label><input id="pw_svd_d_addr" type="text" class="cbi-input-text" placeholder="192.168.1.10" /></div>',
			'<div class="pw-sd-field"><label for="pw_svd_d_port">' .. api.pcdata(translate("Destination port")) .. '</label><input id="pw_svd_d_port" type="number" min="1" max="65535" class="cbi-input-text" placeholder="8080" /></div></div></div>',

			-- Hysteria2 BBR & Obfs
			'<div id="pw_svd_hy2_box" style="display:none;flex-direction:column;gap:8px;padding:10px 12px;border-radius:8px;border:1px solid var(--pw-sub-border,rgba(127,127,127,0.22));background:var(--pw-sub-surface,rgba(127,127,127,0.04));">',
			'<div style="display:flex;align-items:center;gap:7px;"><span class="cbi-checkbox"><input id="pw_svd_hy2_bbr" type="checkbox" class="cbi-input-checkbox" checked="checked" onchange="window.pwSyncServerDrawerUi()" /><label for="pw_svd_hy2_bbr"></label></span>',
			'<label for="pw_svd_hy2_bbr" style="font-size:12.5px;font-weight:600;cursor:pointer;user-select:none;">' .. api.pcdata(translate("Client BBR Flow Control")) .. '</label></div>',
			'<div class="pw-sd-grid2" id="pw_svd_hy2_bw_row" style="display:none;">',
			'<div class="pw-sd-field"><label for="pw_svd_hy2_up">' .. api.pcdata(translate("Max upload Mbps")) .. '</label><input id="pw_svd_hy2_up" type="number" min="1" class="cbi-input-text" placeholder="100" /></div>',
			'<div class="pw-sd-field"><label for="pw_svd_hy2_down">' .. api.pcdata(translate("Max download Mbps")) .. '</label><input id="pw_svd_hy2_down" type="number" min="1" class="cbi-input-text" placeholder="300" /></div></div>',
			'<div class="pw-sd-field"><label for="pw_svd_hy2_obfs">' .. api.pcdata(translate("Obfs Password")) .. ' (Salamander)</label>',
			'<input id="pw_svd_hy2_obfs" type="text" class="cbi-input-text" placeholder="' .. api.pcdata(translate("Disable")) .. '" autocomplete="off" spellcheck="false" /></div></div>',

			-- Authorized Users & Inline Quick-User Creator
			'<div id="pw_svd_users_box" style="display:none;flex-direction:column;gap:8px;padding:10px 12px;border-radius:8px;border:1px solid var(--pw-sub-border,rgba(127,127,127,0.22));background:var(--pw-sub-surface,rgba(127,127,127,0.04));">',
			'<div style="display:flex;align-items:center;justify-content:space-between;flex-wrap:wrap;gap:6px;">',
			'<span style="font-size:12.5px;font-weight:700;">👤 ' .. api.pcdata(translate("Authorized Users")) .. '</span>',
			'<button type="button" id="pw_svd_new_user_toggle" class="btn cbi-button cbi-button-action" style="margin:0 !important;padding:1px 8px;font-size:11.5px;" onclick="window.pwToggleSrvInlineUser()">' .. api.pcdata(translate("+ Create & Bind New User")) .. '</button></div>',
			'<div id="pw_svd_users_hint" style="font-size:11.5px;opacity:0.75;"></div>',
			'<div id="pw_svd_users_list" style="display:flex;flex-wrap:wrap;gap:6px;"></div>',
			'<div id="pw_svd_inline_user_wrap" style="display:none;flex-direction:column;gap:7px;padding:8px 10px;border-radius:7px;border:1px dashed rgba(59,130,246,0.38);background:rgba(59,130,246,0.05);">',
			'<div id="pw_svd_no_users_tip" style="display:none;font-size:11.5px;font-weight:600;opacity:0.86;">' .. api.pcdata(translate("No users created yet — fill below to create & bind one automatically:")) .. '</div>',
			'<div class="pw-sd-grid2">',
			'<div class="pw-sd-field"><label for="pw_svd_new_uname">' .. api.pcdata(translate("New Username")) .. '</label><input id="pw_svd_new_uname" type="text" class="cbi-input-text" autocomplete="off" spellcheck="false" /></div>',
			'<div class="pw-sd-field"><label for="pw_svd_new_upass">' .. api.pcdata(translate("New Password")) .. '</label>',
			'<div style="display:flex;align-items:center;gap:4px;"><input id="pw_svd_new_upass" type="password" class="cbi-input-text" style="flex:1 1 auto;min-width:0;" autocomplete="new-password" spellcheck="false" />',
			'<button type="button" id="pw_svd_new_upass_eye" class="btn cbi-button cbi-button-neutral" style="margin:0 !important;padding:0 7px;" onclick="window.pwToggleSrvEye(\'pw_svd_new_upass\',\'pw_svd_new_upass_eye\')">👁</button>',
			'<button type="button" class="btn cbi-button cbi-button-action" style="margin:0 !important;padding:0 7px;font-size:11.5px;" onclick="window.pwGenSrvUserRandom(\'pw_svd_new_upass\',\'pw_svd_new_upass_eye\')">🎲</button></div></div>',
			'</div></div></div>',

			-- TLS & 1-Click Self-Signed Cert Block
			'<div id="pw_svd_tls_box" style="display:none;flex-direction:column;gap:8px;padding:10px 12px;border-radius:8px;border:1px solid var(--pw-sub-border,rgba(127,127,127,0.22));background:var(--pw-sub-surface,rgba(127,127,127,0.04));">',
			'<div id="pw_svd_tls_chk_row" style="display:flex;align-items:center;gap:7px;"><span class="cbi-checkbox"><input id="pw_svd_tls" type="checkbox" class="cbi-input-checkbox" onchange="window.pwSyncServerDrawerUi()" /><label for="pw_svd_tls"></label></span>',
			'<label for="pw_svd_tls" style="font-size:12.5px;font-weight:700;cursor:pointer;user-select:none;">🔒 ' .. api.pcdata(translate("Enable HTTPS (TLS)")) .. '</label></div>',
			'<div id="pw_svd_tls_inner" style="display:flex;flex-direction:column;gap:8px;">',
			'<div class="pw-sd-field"><label for="pw_svd_tls_mode" style="display:flex;align-items:center;justify-content:space-between;flex-wrap:wrap;gap:6px;"><span>' .. api.pcdata(translate("Certificate Mode")) .. '</span>',
			'<button type="button" id="pw_svd_gen_cert_btn" class="btn cbi-button cbi-button-action" style="margin:0 !important;padding:1px 8px;font-size:11.5px;" onclick="window.pwGenSrvSelfSignedTls(this)">⚡ ' .. api.pcdata(translate("1-Click Self-Signed Cert (10Y)")) .. '</button></label>',
			'<select id="pw_svd_tls_mode" class="cbi-input-select" onchange="window.pwSyncServerDrawerUi()">',
			'<option value="1">' .. api.pcdata(translate("Paste / 1-Click Self-Signed PEM (Recommended)")) .. '</option>',
			'<option value="0">' .. api.pcdata(translate("Router Local Certificate File Paths")) .. '</option></select></div>',
			'<div id="pw_svd_pem_wrap" style="display:flex;flex-direction:column;gap:7px;">',
			'<div class="pw-sd-field"><label for="pw_svd_tls_cert">' .. api.pcdata(translate("TLS Certificate (PEM)")) .. '</label>',
			'<textarea id="pw_svd_tls_cert" class="cbi-input-textarea" rows="3" placeholder="-----BEGIN CERTIFICATE-----" style="font-family:ui-monospace,SFMono-Regular,Menlo,monospace;font-size:11.5px;"></textarea></div>',
			'<div class="pw-sd-field"><label for="pw_svd_tls_key">' .. api.pcdata(translate("TLS Private Key (PEM)")) .. '</label>',
			'<textarea id="pw_svd_tls_key" class="cbi-input-textarea" rows="3" placeholder="-----BEGIN PRIVATE KEY-----" style="font-family:ui-monospace,SFMono-Regular,Menlo,monospace;font-size:11.5px;"></textarea></div></div>',
			'<div id="pw_svd_path_wrap" style="display:none;flex-direction:column;gap:7px;">',
			'<div class="pw-sd-field"><label for="pw_svd_tls_cert_file">' .. api.pcdata(translate("Path to the certificate file")) .. '</label><input id="pw_svd_tls_cert_file" type="text" class="cbi-input-text" placeholder="/etc/ssl/fullchain.crt" /></div>',
			'<div class="pw-sd-field"><label for="pw_svd_tls_key_file">' .. api.pcdata(translate("Path to the private key file")) .. '</label><input id="pw_svd_tls_key_file" type="text" class="cbi-input-text" placeholder="/etc/ssl/private.key" /></div></div>',
			'</div></div>',

			-- Firewall WAN Allow, Accept LAN, Log
			'<div style="display:flex;flex-direction:column;gap:9px;padding:10px 12px;border-radius:8px;border:1px solid var(--pw-sub-border,rgba(127,127,127,0.22));background:var(--pw-sub-surface,rgba(127,127,127,0.04));">',
			'<div id="pw_svd_fw_row" style="display:flex;flex-direction:column;gap:2px;">',
			'<div style="display:flex;align-items:center;gap:7px;"><span class="cbi-checkbox"><input id="pw_svd_fw_allow" type="checkbox" class="cbi-input-checkbox" /><label for="pw_svd_fw_allow"></label></span>',
			'<label for="pw_svd_fw_allow" style="font-size:12.5px;font-weight:600;cursor:pointer;user-select:none;">' .. api.pcdata(translate("Auto Allow WAN Port in Firewall")) .. '</label></div>',
			'<div style="font-size:11.5px;line-height:1.4;opacity:0.75;padding-left:22px;">' .. api.pcdata(translate("Automatically open this TCP/UDP port on WAN via procd in-memory fw4 rule (zero /etc/config/firewall clutter).")) .. '</div></div>',
			'<div id="pw_svd_lan_row" style="display:flex;flex-direction:column;gap:2px;">',
			'<div style="display:flex;align-items:center;gap:7px;"><span class="cbi-checkbox"><input id="pw_svd_accept_lan" type="checkbox" class="cbi-input-checkbox" /><label for="pw_svd_accept_lan"></label></span>',
			'<label for="pw_svd_accept_lan" style="font-size:12.5px;font-weight:600;cursor:pointer;user-select:none;">' .. api.pcdata(translate("Accept LAN Access (Home-Access Mode)")) .. '</label></div>',
			'<div style="font-size:11.5px;line-height:1.4;opacity:0.75;padding-left:22px;">' .. api.pcdata(translate("Allow connected clients to access router admin & LAN devices (enable for self-hosted home-access nodes).")) .. '</div></div>',
			'<div style="display:flex;align-items:center;justify-content:space-between;flex-wrap:wrap;gap:8px;">',
			'<div style="display:flex;align-items:center;gap:7px;"><span class="cbi-checkbox"><input id="pw_svd_log" type="checkbox" class="cbi-input-checkbox" /><label for="pw_svd_log"></label></span>',
			'<label for="pw_svd_log" style="font-size:12.5px;font-weight:600;cursor:pointer;user-select:none;">' .. api.pcdata(translate("Enable") .. " " .. translate("Log")) .. '</label></div>',
			'<button type="button" id="pw_svd_view_log_btn" class="btn cbi-button cbi-button-neutral" style="display:none;margin:0 !important;padding:1px 9px;font-size:11.5px;" onclick="window.pwOpenSrvDrawerLog()">📄 ' .. api.pcdata(translate("View Log")) .. '</button>',
			'</div></div>',
			'</div>', -- end #pw_svd_quick_fields

			'<div id="pw_svd_err" style="display:none;padding:8px 10px;border-radius:7px;border:1px solid rgba(220,38,38,0.38);background:rgba(220,38,38,0.09);color:#dc2626;font-size:12px;font-weight:600;line-height:1.45;"></div>',
			'</div>',
			'<div class="pw-sd-foot">',
			'<div style="display:flex;align-items:center;gap:8px;">',
			'<button type="button" class="btn cbi-button cbi-button-neutral" style="margin:0 !important;" onclick="window.pwCloseServerDrawer()">' .. api.pcdata(translate("Cancel")) .. '</button>',
			'<a id="pw_svd_full_link" href="#" style="display:none;font-size:12px;font-weight:600;text-decoration:underline;opacity:0.86;">' .. api.pcdata(translate("Full Protocol Settings →")) .. '</a>',
			'</div>',
			'<div style="display:flex;align-items:center;gap:8px;flex-wrap:wrap;">',
			'<button type="button" id="pw_svd_btn_save" class="btn cbi-button cbi-button-save" style="margin:0 !important;" onclick="window.pwSaveServerDrawer(false)">' .. api.pcdata(translate("Save")) .. '</button>',
			'<button type="button" id="pw_svd_btn_apply" class="btn cbi-button cbi-button-apply" style="margin:0 !important;" onclick="window.pwSaveServerDrawer(true)">' .. api.pcdata(translate("Save & Apply")) .. '</button>',
			'</div></div></div></div>',
		}

		return table.concat(html_parts, "\n") .. [===[
		<script type="text/javascript">
		(function() {
			var SC = ]===] .. cfg_json .. [===[;
			var esc = function(s) { return String(s == null ? "" : s).replace(/[&<>"']/g, function(c) { return ({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"})[c]; }); };
			var userMap = Object.create(null);
			var srvMap = Object.create(null);
			(SC.users || []).forEach(function(u) { if (u && u.id) userMap[u.id] = u; });
			(SC.servers || []).forEach(function(s) { if (s && s.id) srvMap[s.id] = s; });

			var USER_REQ_PROTOS = { trojan: 1, hysteria2: 1, anytls: 1, vmess: 1, vless: 1, tuic: 1, naive: 1 };
			var USER_OPT_PROTOS = { mixed: 1, socks: 1, http: 1, shadowsocks: 1, wireguard: 1, masque: 1 };
			var IMPLICIT_TLS_PROTOS = { hysteria2: 1, anytls: 1, tuic: 1, naive: 1, masque: 1 };
			var OPT_TLS_PROTOS = { http: 1, trojan: 1, vmess: 1, vless: 1 };

			function genUuidLocal() {
				var hex = "0123456789abcdef";
				var arr = [];
				if (window.crypto && crypto.getRandomValues) {
					var b = new Uint8Array(16);
					crypto.getRandomValues(b);
					b[6] = (b[6] & 0x0f) | 0x40;
					b[8] = (b[8] & 0x3f) | 0x80;
					for (var i = 0; i < 16; i++) arr.push(hex[b[i] >> 4] + hex[b[i] & 15]);
				} else {
					for (var j = 0; j < 16; j++) {
						var r = Math.floor(Math.random() * 256);
						if (j === 6) r = (r & 0x0f) | 0x40;
						if (j === 8) r = (r & 0x3f) | 0x80;
						arr.push(hex[r >> 4] + hex[r & 15]);
					}
				}
				return arr.slice(0,4).join("") + "-" + arr.slice(4,6).join("") + "-" + arr.slice(6,8).join("") + "-" + arr.slice(8,10).join("") + "-" + arr.slice(10,16).join("");
			}

			function genRandTokenLocal(len) {
				var chars = "ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789";
				var out = "";
				if (window.crypto && crypto.getRandomValues) {
					var b = new Uint8Array(len || 16);
					crypto.getRandomValues(b);
					for (var i = 0; i < b.length; i++) out += chars.charAt(b[i] % chars.length);
				} else {
					for (var j = 0; j < (len || 16); j++) out += chars.charAt(Math.floor(Math.random() * chars.length));
				}
				return out;
			}

			window.pwToggleSrvEye = function(inpId, btnId, forceMask) {
				var inp = document.getElementById(inpId);
				var btn = document.getElementById(btnId);
				if (!inp) return;
				if (forceMask === true) {
					inp.type = "password";
					if (btn) btn.textContent = "👁";
					return;
				}
				var show = (inp.type === "password");
				inp.type = show ? "text" : "password";
				if (btn) btn.textContent = show ? "🙈" : "👁";
			};

			window.pwGenSrvUserRandom = function(inpId, eyeId) {
				var inp = document.getElementById(inpId);
				if (!inp) return;
				inp.value = genRandTokenLocal(16);
				inp.type = "text";
				var eye = eyeId && document.getElementById(eyeId);
				if (eye) eye.textContent = "🙈";
			};

			window.pwGenSrvUserUuid = function() {
				var inp = document.getElementById("pw_sud_uuid");
				if (inp) inp.value = genUuidLocal();
			};

			window.pwGenSrvUserWgPair = function() {
				fetch(SC.gen_key_url + "?kind=wg_keypair", { credentials: "same-origin" })
					.then(function(r) { return r.json(); })
					.then(function(res) {
						if (res && res.ok && res.private_key && res.public_key) {
							document.getElementById("pw_sud_wg_priv").value = res.private_key;
							document.getElementById("pw_sud_wg_pub").value = res.public_key;
						} else if (window.pwToast) {
							window.pwToast((res && res.message) || SC.i18n.gen_fail, "err");
						}
					});
			};

			window.pwGenSrvUserWgPsk = function() {
				fetch(SC.gen_key_url + "?kind=wg_psk", { credentials: "same-origin" })
					.then(function(r) { return r.json(); })
					.then(function(res) {
						if (res && res.ok && res.value) {
							var inp = document.getElementById("pw_sud_wg_psk");
							if (inp) { inp.value = res.value; inp.type = "text"; }
						}
					});
			};

			function showBoxErr(elId, msg) {
				var el = document.getElementById(elId);
				if (!el) return;
				if (!msg) { el.style.display = "none"; el.textContent = ""; return; }
				el.textContent = "⚠ " + msg;
				el.style.display = "block";
			}

			function isSrvMainSwitchOn() {
				var chk = document.querySelector('input[type="checkbox"][name$=".global.enable"]');
				if (chk) return !!chk.checked;
				return !!SC.srv_enabled;
			}

			var srvKeysBound = false;
			function bindSrvDrawerKeysOnce() {
				if (srvKeysBound) return;
				srvKeysBound = true;
				document.addEventListener("keydown", function(ev) {
					var um = document.getElementById("pw_srv_user_drawer_mask");
					var sm = document.getElementById("pw_srv_inst_drawer_mask");
					var uOpen = !!(um && um.classList.contains("is-open"));
					var sOpen = !!(sm && sm.classList.contains("is-open"));
					if (!uOpen && !sOpen) return;
					if (ev.key === "Escape") {
						ev.preventDefault();
						ev.stopPropagation();
						if (uOpen) window.pwCloseServerUserDrawer();
						else window.pwCloseServerDrawer();
					} else if (ev.key === "Enter" && ev.target && ev.target.tagName === "INPUT" && ev.target.type !== "checkbox" && ev.target.type !== "button") {
						ev.preventDefault();
						if (uOpen) window.pwSaveServerUserDrawer(false);
						else window.pwSaveServerDrawer(false);
					}
				}, true);
			}

			/* ---------------- Server User Side Drawer ---------------- */
			window.pwOpenServerUserDrawer = function(rawUid) {
				var uid = String(rawUid || "").trim();
				var mask = document.getElementById("pw_srv_user_drawer_mask");
				if (!mask) return;
				if (mask.parentNode !== document.body) document.body.appendChild(mask);
				if (typeof window.pwSyncNativeTheme === "function") window.pwSyncNativeTheme();
				bindSrvDrawerKeysOnce();

				var isEdit = (uid !== "" && !!userMap[uid]);
				var u = isEdit ? userMap[uid] : null;
				document.getElementById("pw_sud_id").value = isEdit ? uid : "";
				document.getElementById("pw_sud_title").textContent = isEdit ? SC.i18n.edit_usr_title : SC.i18n.new_usr_title;
				document.getElementById("pw_sud_username").value = isEdit ? (u.username || "") : "";
				document.getElementById("pw_sud_password").value = isEdit ? (u.password || "") : "";
				window.pwToggleSrvEye("pw_sud_password", "pw_sud_pass_eye", true);
				document.getElementById("pw_sud_uuid").value = isEdit ? (u.uuid || genUuidLocal()) : genUuidLocal();
				document.getElementById("pw_sud_wg_pub").value = isEdit ? (u.wg_pub || "") : "";
				document.getElementById("pw_sud_wg_priv").value = isEdit ? (u.wg_priv || "") : "";
				window.pwToggleSrvEye("pw_sud_wg_priv", "pw_sud_wg_priv_eye", true);
				document.getElementById("pw_sud_wg_psk").value = isEdit ? (u.wg_psk || "") : "";
				window.pwToggleSrvEye("pw_sud_wg_psk", "pw_sud_wg_psk_eye", true);
				document.getElementById("pw_sud_allowed_ips").value = isEdit ? (u.allowed_ips || "") : "";

				var wgDet = document.getElementById("pw_sud_wg_details");
				if (wgDet) wgDet.open = !!(isEdit && (u.wg_pub || u.wg_priv || u.wg_psk || u.allowed_ips));

				var refsBar = document.getElementById("pw_sud_refs_bar");
				if (refsBar) {
					if (isEdit && Array.isArray(u.refs) && u.refs.length > 0) {
						refsBar.innerHTML = '<span class="pw-pill pw-pill-blue">' + esc(SC.i18n.usr_refs + ": " + u.refs.join(", ")) + '</span>';
						refsBar.style.display = "flex";
					} else {
						refsBar.innerHTML = "";
						refsBar.style.display = "none";
					}
				}
				if (window.pwClearScopeErrors) window.pwClearScopeErrors(mask, "pw_sud_err");
				else showBoxErr("pw_sud_err", "");
				if (window.pwSetReqStar) {
					window.pwSetReqStar("pw_sud_username", true, SC.i18n.req_tip);
					window.pwSetReqStar("pw_sud_uuid", true, SC.i18n.req_tip);
				}
				mask.classList.add("is-open");
				setTimeout(function() {
					var uInp = document.getElementById("pw_sud_username");
					if (uInp && !isEdit) uInp.focus();
				}, 40);
			};

			window.pwCloseServerUserDrawer = function() {
				var mask = document.getElementById("pw_srv_user_drawer_mask");
				if (mask) mask.classList.remove("is-open");
				showBoxErr("pw_sud_err", "");
			};

			window.pwSaveServerUserDrawer = function(applyNow) {
				var mask = document.getElementById("pw_srv_user_drawer_mask");
				if (window.pwClearScopeErrors) window.pwClearScopeErrors(mask, "pw_sud_err");
				else showBoxErr("pw_sud_err", "");
				var uid = (document.getElementById("pw_sud_id") || {}).value || "";
				var uname = ((document.getElementById("pw_sud_username") || {}).value || "").trim();
				if (!uname || uname.length > 64 || /[\x00-\x1f\x7f\s:]/.test(uname)) {
					if (window.pwFocusFieldError) window.pwFocusFieldError("pw_sud_username", SC.i18n.usr_empty_err, { bannerId: "pw_sud_err" });
					else showBoxErr("pw_sud_err", SC.i18n.usr_empty_err);
					return;
				}
				var dup = false;
				Object.keys(userMap).forEach(function(k) {
					if (k !== uid && userMap[k].username === uname) dup = true;
				});
				if (dup) {
					if (window.pwFocusFieldError) window.pwFocusFieldError("pw_sud_username", SC.i18n.usr_dup_err, { bannerId: "pw_sud_err" });
					else showBoxErr("pw_sud_err", SC.i18n.usr_dup_err);
					return;
				}
				var uuidInp = document.getElementById("pw_sud_uuid");
				var uuid = (uuidInp && uuidInp.value || "").trim() || genUuidLocal();
				if (uuidInp && !uuidInp.value.trim()) uuidInp.value = uuid;
				if (!/^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$/.test(uuid)) {
					if (window.pwFocusFieldError) window.pwFocusFieldError("pw_sud_uuid", SC.i18n.uuid_err, { bannerId: "pw_sud_err" });
					else showBoxErr("pw_sud_err", SC.i18n.uuid_err);
					return;
				}
				var wgFields = ["pw_sud_wg_pub", "pw_sud_wg_priv", "pw_sud_wg_psk"];
				for (var wi = 0; wi < wgFields.length; wi++) {
					var wv = ((document.getElementById(wgFields[wi]) || {}).value || "").trim();
					if (wv && window.pwB64ByteLen && window.pwB64ByteLen(wv) !== 32) {
						if (window.pwFocusFieldError) window.pwFocusFieldError(wgFields[wi], SC.i18n.wg_key_err, { bannerId: "pw_sud_err" });
						else showBoxErr("pw_sud_err", SC.i18n.wg_key_err);
						return;
					}
				}
				var rawAips = ((document.getElementById("pw_sud_allowed_ips") || {}).value || "").trim();
				if (rawAips && window.pwIsValidCidrOrIp) {
					var aipToks = rawAips.split(/[,\s]+/).filter(Boolean);
					for (var ai = 0; ai < aipToks.length; ai++) {
						var normTok = window.pwNormNetStr ? window.pwNormNetStr(aipToks[ai], "nospace") : aipToks[ai];
						if (!window.pwIsValidCidrOrIp(normTok)) {
							if (window.pwFocusFieldError) window.pwFocusFieldError("pw_sud_allowed_ips", SC.i18n.aip_err, { bannerId: "pw_sud_err" });
							else showBoxErr("pw_sud_err", SC.i18n.aip_err);
							return;
						}
					}
				}

				showBoxErr("pw_sud_err", "");
				var bSave = document.getElementById("pw_sud_btn_save");
				var bApply = document.getElementById("pw_sud_btn_apply");
				var oSave = bSave ? bSave.textContent : "";
				var oApply = bApply ? bApply.textContent : "";
				if (bSave) bSave.disabled = true;
				if (bApply) bApply.disabled = true;
				if (applyNow && bApply) bApply.textContent = "⏳ " + SC.i18n.saving;
				else if (bSave) bSave.textContent = "⏳ " + SC.i18n.saving;

				var fd = new FormData();
				fd.append("id", uid);
				fd.append("username", uname);
				fd.append("password", (document.getElementById("pw_sud_password") || {}).value || "");
				fd.append("uuid", uuid);
				fd.append("wireguard_public_key", ((document.getElementById("pw_sud_wg_pub") || {}).value || "").trim());
				fd.append("wireguard_private_key", ((document.getElementById("pw_sud_wg_priv") || {}).value || "").trim());
				fd.append("wireguard_pre_shared_key", ((document.getElementById("pw_sud_wg_psk") || {}).value || "").trim());
				fd.append("allowed_ips", ((document.getElementById("pw_sud_allowed_ips") || {}).value || "").trim());
				fd.append("apply", applyNow ? "1" : "0");

				fetch(SC.save_user_url, { method: "POST", body: fd, credentials: "same-origin" })
					.then(function(r) { return r.json(); })
					.then(function(res) {
						if (!res || !res.ok) {
							showBoxErr("pw_sud_err", (res && res.message) || SC.i18n.net_err);
							if (bSave) { bSave.disabled = false; bSave.textContent = oSave; }
							if (bApply) { bApply.disabled = false; bApply.textContent = oApply; }
							return;
						}
						window.pwCloseServerUserDrawer();
						if (window.pwToast) {
							window.pwToast("✓ " + (applyNow ? SC.i18n.usr_applied : (res.created ? SC.i18n.usr_created : SC.i18n.usr_saved)), "ok");
						}
						if (typeof window.pwClearFormDirty === "function") window.pwClearFormDirty();
						setTimeout(function() { window.location.reload(); }, 180);
					})
					.catch(function() {
						showBoxErr("pw_sud_err", SC.i18n.net_err);
						if (bSave) { bSave.disabled = false; bSave.textContent = oSave; }
						if (bApply) { bApply.disabled = false; bApply.textContent = oApply; }
					});
			};

			/* ---------------- Server Instance Side Drawer ---------------- */
			function nextFreeServerPort(excludeSid) {
				var used = Object.create(null);
				Object.keys(srvMap).forEach(function(k) {
					if (k === excludeSid) return;
					var sv = srvMap[k];
					if (sv && sv.custom !== "1" && sv.port >= 1 && sv.port <= 65535) used[sv.port] = true;
				});
				var cand = 10443;
				while (used[cand] && cand < 65500) cand++;
				return cand;
			}

			function nextDefaultServerRemark() {
				var used = Object.create(null);
				Object.keys(srvMap).forEach(function(k) {
					var r = (srvMap[k] && srvMap[k].remarks) || "";
					if (r) used[r] = true;
				});
				var idx = 1;
				var base = SC.base_srv_label || "Server";
				while (used[base + " " + idx]) idx++;
				return base + " " + idx;
			}

			function renderUserCheckList(selectedIds) {
				var box = document.getElementById("pw_svd_users_list");
				if (!box) return;
				var selSet = Object.create(null);
				(selectedIds || []).forEach(function(x) { selSet[x] = true; });
				var list = SC.users || [];
				if (!list.length) {
					box.innerHTML = "";
					box.style.display = "none";
					return;
				}
				box.style.display = "flex";
				box.innerHTML = list.map(function(u) {
					var chk = selSet[u.id] ? ' checked="checked"' : '';
					return '<label style="display:inline-flex;align-items:center;gap:5px;padding:4px 9px;border-radius:999px;border:1px solid rgba(127,127,127,0.28);background:rgba(127,127,127,0.05);font-size:12px;cursor:pointer;user-select:none;">'
						+ '<input type="checkbox" class="cbi-input-checkbox pw-svd-user-chk" value="' + esc(u.id) + '"' + chk + ' />'
						+ '<span>' + esc(u.username || u.id) + '</span></label>';
				}).join("");
			}

			window.pwToggleSrvInlineUser = function(forceState) {
				var wrap = document.getElementById("pw_svd_inline_user_wrap");
				if (!wrap) return;
				var show = (typeof forceState === "boolean") ? forceState : (wrap.style.display === "none");
				wrap.style.display = show ? "flex" : "none";
				if (show) {
					var uInp = document.getElementById("pw_svd_new_uname");
					if (uInp && !uInp.value) uInp.focus();
				}
			};

			window.pwGenSrvSsKey = function() {
				var m = (document.getElementById("pw_svd_ss_method") || {}).value || "2022-blake3-aes-128-gcm";
				fetch(SC.gen_key_url + "?kind=ss_key&param=" + encodeURIComponent(m), { credentials: "same-origin" })
					.then(function(r) { return r.json(); })
					.then(function(res) {
						if (res && res.ok && res.value) {
							var inp = document.getElementById("pw_svd_ss_pwd");
							if (inp) {
								inp.value = res.value;
								inp.type = "text";
								var eye = document.getElementById("pw_svd_ss_eye");
								if (eye) eye.textContent = "🙈";
							}
						}
					});
			};

			window.pwGenSrvSelfSignedTls = function(btn) {
				if (btn) btn.disabled = true;
				var modeSel = document.getElementById("pw_svd_tls_mode");
				if (modeSel) modeSel.value = "1";
				window.pwSyncServerDrawerUi();
				fetch(SC.gen_key_url + "?kind=tls_keypair&param=www.bing.com", { credentials: "same-origin" })
					.then(function(r) { return r.json(); })
					.then(function(res) {
						if (res && res.ok && res.certificate && res.private_key) {
							document.getElementById("pw_svd_tls_cert").value = res.certificate;
							document.getElementById("pw_svd_tls_key").value = res.private_key;
						} else {
							showBoxErr("pw_svd_err", (res && res.message) || SC.i18n.gen_fail);
						}
					})
					.catch(function() { showBoxErr("pw_svd_err", SC.i18n.net_err); })
					.finally(function() { if (btn) btn.disabled = false; });
			};

			window.pwOpenSrvDrawerLog = function() {
				var sid = (document.getElementById("pw_svd_id") || {}).value || "";
				if (!sid) return;
				window.open(SC.srv_log_url + "?id=" + encodeURIComponent(sid), "_blank");
			};

			window.pwSyncServerDrawerUi = function() {
				showBoxErr("pw_svd_err", "");
				var sid = (document.getElementById("pw_svd_id") || {}).value || "";
				var isEdit = (sid !== "" && !!srvMap[sid]);
				var sv = isEdit ? srvMap[sid] : null;
				var isCustom = !!(isEdit && sv.custom === "1");
				var protoSel = document.getElementById("pw_svd_proto");
				var proto = isEdit ? (sv.protocol || "mixed") : ((protoSel && protoSel.value) || "mixed");
				if (isEdit && !sv.has_adv && protoSel && protoSel.value) proto = protoSel.value;

				var selOpt = protoSel && protoSel.options && protoSel.selectedIndex >= 0 ? protoSel.options[protoSel.selectedIndex] : null;
				var isTierBCreate = (!isEdit && selOpt && selOpt.getAttribute("data-tier") === "full");

				var enOn = !!(document.getElementById("pw_svd_enable") && document.getElementById("pw_svd_enable").checked);
				var autoWrap = document.getElementById("pw_svd_auto_main_wrap");
				if (autoWrap) autoWrap.style.display = (enOn && !isSrvMainSwitchOn()) ? "flex" : "none";

				var protoRow = document.getElementById("pw_svd_proto_row");
				if (protoRow) protoRow.style.display = (!isEdit || (!sv.has_adv && !isCustom)) ? "" : "none";

				var portWrap = document.getElementById("pw_svd_port_wrap");
				if (portWrap) portWrap.style.display = (isCustom || (!isEdit && proto === "custom")) ? "none" : "";

				var handoffTip = document.getElementById("pw_svd_full_handoff_tip");
				if (handoffTip) handoffTip.style.display = isTierBCreate ? "block" : "none";

				var advTip = document.getElementById("pw_svd_adv_preserve_tip");
				if (advTip) advTip.style.display = (isEdit && sv.has_adv) ? "block" : "none";

				var qBox = document.getElementById("pw_svd_quick_fields");
				if (qBox) qBox.style.display = isTierBCreate ? "none" : "flex";

				var bSave = document.getElementById("pw_svd_btn_save");
				var bApply = document.getElementById("pw_svd_btn_apply");
				if (isTierBCreate) {
					if (bSave) bSave.style.display = "none";
					if (bApply) bApply.textContent = SC.i18n.next_full;
				} else {
					if (bSave) { bSave.style.display = ""; bSave.textContent = SC.i18n.save_txt; }
					if (bApply) bApply.textContent = SC.i18n.apply_txt;
				}

				var fullLink = document.getElementById("pw_svd_full_link");
				if (fullLink) {
					if (isEdit) {
						fullLink.href = SC.full_srv_url + "/" + encodeURIComponent(sid);
						fullLink.style.display = "inline";
					} else {
						fullLink.style.display = "none";
					}
				}

				if (!isTierBCreate) {
					document.getElementById("pw_svd_ss_box").style.display = (!isCustom && proto === "shadowsocks") ? "flex" : "none";
					document.getElementById("pw_svd_direct_box").style.display = (!isCustom && proto === "direct") ? "flex" : "none";
					document.getElementById("pw_svd_hy2_box").style.display = (!isCustom && proto === "hysteria2") ? "flex" : "none";
					var bbrOn = !!(document.getElementById("pw_svd_hy2_bbr") && document.getElementById("pw_svd_hy2_bbr").checked);
					document.getElementById("pw_svd_hy2_bw_row").style.display = bbrOn ? "none" : "";

					var hasUsers = !isCustom && !!(USER_REQ_PROTOS[proto] || USER_OPT_PROTOS[proto]);
					document.getElementById("pw_svd_users_box").style.display = hasUsers ? "flex" : "none";
					var uHint = document.getElementById("pw_svd_users_hint");
					if (uHint) uHint.textContent = USER_REQ_PROTOS[proto] ? SC.i18n.user_req_hint : SC.i18n.user_opt_hint;

					var hasReality = !!(isEdit && sv.reality === "1");
					var isImplicitTls = !!IMPLICIT_TLS_PROTOS[proto];
					var isOptTls = !!OPT_TLS_PROTOS[proto];
					var showTlsBox = !isCustom && !hasReality && (isImplicitTls || isOptTls) && (!isEdit || !sv.has_adv || sv.tls === "1" || isImplicitTls);
					var tlsBox = document.getElementById("pw_svd_tls_box");
					tlsBox.style.display = showTlsBox ? "flex" : "none";
					var tlsChkRow = document.getElementById("pw_svd_tls_chk_row");
					var tlsChk = document.getElementById("pw_svd_tls");
					if (tlsChkRow) tlsChkRow.style.display = isImplicitTls ? "none" : "flex";
					var tlsActive = isImplicitTls || !!(tlsChk && tlsChk.checked);
					document.getElementById("pw_svd_tls_inner").style.display = tlsActive ? "flex" : "none";
					var usePem = (document.getElementById("pw_svd_tls_mode").value !== "0");
					document.getElementById("pw_svd_pem_wrap").style.display = usePem ? "flex" : "none";
					document.getElementById("pw_svd_path_wrap").style.display = usePem ? "none" : "flex";
					var genBtn = document.getElementById("pw_svd_gen_cert_btn");
					if (genBtn) genBtn.style.display = usePem ? "" : "none";

					document.getElementById("pw_svd_fw_row").style.display = isCustom ? "none" : "flex";
					document.getElementById("pw_svd_lan_row").style.display = isCustom ? "none" : "flex";
					var logBtn = document.getElementById("pw_svd_view_log_btn");
					if (logBtn) logBtn.style.display = (isEdit && sv.has_log_file) ? "" : "none";

					if (window.pwSetReqStar) {
						var ssMethod = ((document.getElementById("pw_svd_ss_method") || {}).value || "2022-blake3-aes-128-gcm").toLowerCase();
						var is2022 = (ssMethod.indexOf("2022-blake3-") === 0);
						var checkedUsersCnt = document.querySelectorAll("#pw_svd_users_list .pw-svd-user-chk:checked").length;
						window.pwSetReqStar("pw_svd_ss_pwd", !isCustom && proto === "shadowsocks" && ssMethod !== "none" && (is2022 || checkedUsersCnt === 0), SC.i18n.req_tip);
						window.pwSetReqStar("pw_svd_d_addr", !isCustom && proto === "direct", SC.i18n.req_tip);
						window.pwSetReqStar("pw_svd_d_port", !isCustom && proto === "direct", SC.i18n.req_tip);
						window.pwSetReqStar("pw_svd_tls_cert", showTlsBox && tlsActive && usePem, SC.i18n.req_tip);
						window.pwSetReqStar("pw_svd_tls_key", showTlsBox && tlsActive && usePem, SC.i18n.req_tip);
						window.pwSetReqStar("pw_svd_tls_cert_file", showTlsBox && tlsActive && !usePem, SC.i18n.req_tip);
						window.pwSetReqStar("pw_svd_tls_key_file", showTlsBox && tlsActive && !usePem, SC.i18n.req_tip);
						var needUpw = (proto === "trojan" || proto === "hysteria2" || proto === "anytls" || proto === "tuic" || proto === "naive" || (proto === "shadowsocks" && ssMethod !== "none"));
						window.pwSetReqStar("pw_svd_new_upass", needUpw, SC.i18n.req_tip);
					}
				}
				if (window.pwSetReqStar) {
					window.pwSetReqStar("pw_svd_remarks", true, SC.i18n.req_tip);
					window.pwSetReqStar("pw_svd_port", !isCustom && !(isTierBCreate && proto === "custom"), SC.i18n.req_tip);
				}

				var pillBar = document.getElementById("pw_svd_pill_bar");
				if (pillBar) {
					var pTxt = isCustom ? "Custom JSON" : (proto.toUpperCase() + ((proto === "custom") ? "" : (" · :" + ((document.getElementById("pw_svd_port") || {}).value || "10443"))));
					pillBar.innerHTML = '<span class="pw-pill pw-pill-blue">Sing-Box ' + esc(pTxt) + '</span>';
				}
			};

			window.pwOpenServerDrawer = function(rawSid) {
				var sid = String(rawSid || "").trim();
				var mask = document.getElementById("pw_srv_inst_drawer_mask");
				if (!mask) return;
				if (mask.parentNode !== document.body) document.body.appendChild(mask);
				if (typeof window.pwSyncNativeTheme === "function") window.pwSyncNativeTheme();
				bindSrvDrawerKeysOnce();

				var isEdit = (sid !== "" && !!srvMap[sid]);
				var sv = isEdit ? srvMap[sid] : null;
				document.getElementById("pw_svd_id").value = isEdit ? sid : "";
				document.getElementById("pw_svd_title").textContent = isEdit ? SC.i18n.edit_srv_title : SC.i18n.new_srv_title;

				var enVal = isEdit ? (sv.enable !== "0") : true;
				if (isEdit) {
					var domEn = document.getElementById("cbid.kwall_server." + sid + ".enable");
					if (domEn && domEn.type === "checkbox") enVal = !!domEn.checked;
				}
				document.getElementById("pw_svd_enable").checked = enVal;
				document.getElementById("pw_svd_auto_main").checked = true;

				var protoSel = document.getElementById("pw_svd_proto");
				if (protoSel) {
					var targetP = isEdit ? (sv.custom === "1" ? "custom" : (sv.protocol || "mixed")) : "mixed";
					Array.prototype.forEach.call(protoSel.options, function(opt) {
						if (opt.getAttribute("data-tier") === "full") opt.disabled = isEdit;
					});
					protoSel.value = targetP;
					if (!protoSel.value) protoSel.value = "mixed";
				}

				document.getElementById("pw_svd_remarks").value = isEdit ? (sv.remarks || sid) : nextDefaultServerRemark();
				document.getElementById("pw_svd_port").value = String(isEdit ? (sv.port || 10443) : nextFreeServerPort(""));

				document.getElementById("pw_svd_ss_method").value = isEdit ? (sv.method || "2022-blake3-aes-128-gcm") : "2022-blake3-aes-128-gcm";
				document.getElementById("pw_svd_ss_pwd").value = isEdit ? (sv.ss_password || "") : "";
				window.pwToggleSrvEye("pw_svd_ss_pwd", "pw_svd_ss_eye", true);

				document.getElementById("pw_svd_d_proto").value = isEdit ? (sv.d_protocol || "tcp,udp") : "tcp,udp";
				document.getElementById("pw_svd_d_addr").value = isEdit ? (sv.d_address || "") : "";
				document.getElementById("pw_svd_d_port").value = isEdit ? (sv.d_port || "") : "";

				document.getElementById("pw_svd_hy2_bbr").checked = isEdit ? (sv.hy2_bbr === "1") : true;
				document.getElementById("pw_svd_hy2_up").value = isEdit ? (sv.hy2_up || "") : "";
				document.getElementById("pw_svd_hy2_down").value = isEdit ? (sv.hy2_down || "") : "";
				document.getElementById("pw_svd_hy2_obfs").value = isEdit ? (sv.hy2_obfs_pw || "") : "";

				var preUsers = isEdit ? (sv.users || []) : ((SC.users && SC.users.length === 1) ? [SC.users[0].id] : []);
				renderUserCheckList(preUsers);
				var noUsersYet = !(SC.users && SC.users.length > 0);
				document.getElementById("pw_svd_new_uname").value = "";
				document.getElementById("pw_svd_new_upass").value = "";
				window.pwToggleSrvEye("pw_svd_new_upass", "pw_svd_new_upass_eye", true);
				document.getElementById("pw_svd_no_users_tip").style.display = noUsersYet ? "block" : "none";
				document.getElementById("pw_svd_inline_user_wrap").style.display = noUsersYet ? "flex" : "none";

				document.getElementById("pw_svd_tls").checked = isEdit ? (sv.tls === "1") : false;
				var usePemInit = isEdit ? ((sv.tls_use_pem === "1" || (!sv.tls_cert_file && !sv.tls_key_file)) ? "1" : "0") : "1";
				document.getElementById("pw_svd_tls_mode").value = usePemInit;
				document.getElementById("pw_svd_tls_cert").value = isEdit ? (sv.tls_cert || "") : "";
				document.getElementById("pw_svd_tls_key").value = isEdit ? (sv.tls_key || "") : "";
				document.getElementById("pw_svd_tls_cert_file").value = isEdit ? (sv.tls_cert_file || "") : "";
				document.getElementById("pw_svd_tls_key_file").value = isEdit ? (sv.tls_key_file || "") : "";

				document.getElementById("pw_svd_fw_allow").checked = isEdit ? (sv.firewall_allow === "1") : false;
				document.getElementById("pw_svd_accept_lan").checked = isEdit ? (sv.accept_lan === "1") : false;
				var logInit = isEdit ? (sv.log === "1") : false;
				if (isEdit) {
					var domLog = document.getElementById("cbid.kwall_server." + sid + ".log");
					if (domLog && domLog.type === "checkbox") logInit = !!domLog.checked;
				}
				document.getElementById("pw_svd_log").checked = logInit;

				if (window.pwClearScopeErrors) window.pwClearScopeErrors(mask, "pw_svd_err");
				window.pwSyncServerDrawerUi();
				mask.classList.add("is-open");
			};

			window.pwCloseServerDrawer = function() {
				var mask = document.getElementById("pw_srv_inst_drawer_mask");
				if (mask) mask.classList.remove("is-open");
				showBoxErr("pw_svd_err", "");
			};

			window.pwSaveServerDrawer = function(applyNow) {
				var mask = document.getElementById("pw_srv_inst_drawer_mask");
				if (window.pwClearScopeErrors) window.pwClearScopeErrors(mask, "pw_svd_err");
				else showBoxErr("pw_svd_err", "");
				var failSrvField = function(elId, msg) {
					if (elId && window.pwFocusFieldError) window.pwFocusFieldError(elId, msg, { bannerId: "pw_svd_err" });
					else showBoxErr("pw_svd_err", msg);
				};
				var sid = (document.getElementById("pw_svd_id") || {}).value || "";
				var isEdit = (sid !== "" && !!srvMap[sid]);
				var sv = isEdit ? srvMap[sid] : null;
				var isCustom = !!(isEdit && sv.custom === "1");
				var protoSel = document.getElementById("pw_svd_proto");
				var proto = isEdit ? (sv.protocol || "mixed") : ((protoSel && protoSel.value) || "mixed");
				if (isEdit && !sv.has_adv && protoSel && protoSel.value) proto = protoSel.value;

				var isEn = !!document.getElementById("pw_svd_enable").checked;
				var rmk = ((document.getElementById("pw_svd_remarks") || {}).value || "").trim();
				if (!rmk) {
					failSrvField("pw_svd_remarks", SC.i18n.rmk_empty_err);
					return;
				}

				var selOpt = protoSel && protoSel.options && protoSel.selectedIndex >= 0 ? protoSel.options[protoSel.selectedIndex] : null;
				var isTierBCreate = (!isEdit && selOpt && selOpt.getAttribute("data-tier") === "full");
				var portInp = document.getElementById("pw_svd_port");
				var rawPort = window.pwNormNetStr ? window.pwNormNetStr(portInp ? portInp.value : "", "port") : ((portInp && portInp.value) || "").trim();
				if (portInp && portInp.value !== rawPort) portInp.value = rawPort;
				var pNum = Number(rawPort);
				if (!isCustom && !(isTierBCreate && proto === "custom")) {
					if (!rawPort || !Number.isInteger(pNum) || pNum < 1 || pNum > 65535) {
						failSrvField("pw_svd_port", SC.i18n.port_err);
						return;
					}
					if (isEn) {
						var conflictName = "";
						Object.keys(srvMap).forEach(function(k) {
							if (k !== sid && srvMap[k].enable !== "0" && srvMap[k].custom !== "1" && srvMap[k].port === pNum) {
								conflictName = srvMap[k].remarks || k;
							}
						});
						if (conflictName) {
							var msg = SC.i18n.port_dup_tpl.replace("%s", String(pNum)).replace("%s", conflictName);
							failSrvField("pw_svd_port", msg);
							return;
						}
					}
				}

				if (isTierBCreate) {
					var draftId = "srv_new_" + (Math.random().toString(36).slice(2, 10) + "abcdef").slice(0, 6);
					var qp = [
						"enable=" + (isEn ? "1" : "0"),
						"remarks=" + encodeURIComponent(rmk)
					];
					if (proto === "custom") {
						qp.push("custom=1");
					} else {
						qp.push("protocol=" + encodeURIComponent(proto));
						qp.push("port=" + encodeURIComponent(String(pNum)));
					}
					window.location.href = SC.full_srv_url + "/" + draftId + "?" + qp.join("&");
					return;
				}

				var ssMethod = ((document.getElementById("pw_svd_ss_method") || {}).value || "2022-blake3-aes-128-gcm");
				var isSs2022 = (ssMethod.toLowerCase().indexOf("2022-blake3-") === 0);

				var selUsers = [];
				document.querySelectorAll("#pw_svd_users_list .pw-svd-user-chk:checked").forEach(function(c) {
					if (c.value) selUsers.push(c.value);
				});
				var inlineWrap = document.getElementById("pw_svd_inline_user_wrap");
				var newUname = (inlineWrap && inlineWrap.style.display !== "none") ? ((document.getElementById("pw_svd_new_uname") || {}).value || "").trim() : "";
				var newUpass = (inlineWrap && inlineWrap.style.display !== "none") ? ((document.getElementById("pw_svd_new_upass") || {}).value || "") : "";
				var hasInlineUser = (newUname !== "");

				if (hasInlineUser) {
					if (newUname.length > 64 || /[\x00-\x1f\x7f\s:]/.test(newUname)) {
						failSrvField("pw_svd_new_uname", SC.i18n.usr_empty_err);
						return;
					}
					var inlineUdup = false;
					Object.keys(userMap).forEach(function(uk) {
						if (userMap[uk].username === newUname) inlineUdup = true;
					});
					if (inlineUdup) {
						failSrvField("pw_svd_new_uname", SC.i18n.usr_dup_err);
						return;
					}
					if ((proto === "trojan" || proto === "hysteria2" || proto === "anytls" || proto === "tuic" || proto === "naive" || (proto === "shadowsocks" && ssMethod !== "none")) && !newUpass.trim()) {
						failSrvField("pw_svd_new_upass", SC.i18n.pass_empty_err);
						return;
					}
					if (proto === "shadowsocks" && isSs2022 && window.pwCheckSs2022Key) {
						var uKeyChk = window.pwCheckSs2022Key(ssMethod, newUpass.trim());
						if (!uKeyChk.ok) {
							failSrvField("pw_svd_new_upass", uKeyChk.needBytes === 16 ? SC.i18n.ss_16b_err : SC.i18n.ss_32b_err);
							return;
						}
					}
				}
				if (!isCustom && USER_REQ_PROTOS[proto] && selUsers.length === 0 && !hasInlineUser) {
					failSrvField((inlineWrap && inlineWrap.style.display !== "none") ? "pw_svd_new_uname" : "", SC.i18n.need_user_err);
					return;
				}
				if (!isCustom && selUsers.length > 0 && (proto === "trojan" || proto === "hysteria2" || proto === "anytls" || proto === "naive" || (proto === "shadowsocks" && ssMethod !== "none"))) {
					for (var sui = 0; sui < selUsers.length; sui++) {
						var su = userMap[selUsers[sui]];
						if (su && !String(su.password || "").trim()) {
							failSrvField("", SC.i18n.user_no_pwd_tpl.replace("%s", su.username || su.id));
							return;
						}
						if (su && proto === "shadowsocks" && isSs2022 && window.pwCheckSs2022Key) {
							var suChk = window.pwCheckSs2022Key(ssMethod, String(su.password || "").trim());
							if (!suChk.ok) {
								failSrvField("", (su.username || su.id) + ": " + (suChk.needBytes === 16 ? SC.i18n.ss_16b_err : SC.i18n.ss_32b_err));
								return;
							}
						}
					}
				}
				if (!isCustom && proto === "shadowsocks" && ssMethod !== "none") {
					var spw = ((document.getElementById("pw_svd_ss_pwd") || {}).value || "").trim();
					if (!spw && (isSs2022 || (selUsers.length === 0 && !hasInlineUser))) {
						failSrvField("pw_svd_ss_pwd", SC.i18n.ss_pwd_err);
						return;
					}
					if (spw && isSs2022 && window.pwCheckSs2022Key) {
						var ssChk = window.pwCheckSs2022Key(ssMethod, spw);
						if (!ssChk.ok) {
							failSrvField("pw_svd_ss_pwd", ssChk.needBytes === 16 ? SC.i18n.ss_16b_err : SC.i18n.ss_32b_err);
							return;
						}
					}
				}
				if (!isCustom && proto === "direct") {
					var daInp = document.getElementById("pw_svd_d_addr");
					var dpInp = document.getElementById("pw_svd_d_port");
					var da = window.pwNormNetStr ? window.pwNormNetStr(daInp ? daInp.value : "", "nospace").replace(/^\[|\]$/g, "") : ((daInp && daInp.value) || "").trim();
					var dpRaw = window.pwNormNetStr ? window.pwNormNetStr(dpInp ? dpInp.value : "", "port") : ((dpInp && dpInp.value) || "").trim();
					if (daInp && daInp.value !== da) daInp.value = da;
					if (dpInp && dpInp.value !== dpRaw) dpInp.value = dpRaw;
					if (!da) {
						failSrvField("pw_svd_d_addr", SC.i18n.direct_err);
						return;
					}
					if (window.pwIsValidHostOrIp && !window.pwIsValidHostOrIp(da)) {
						failSrvField("pw_svd_d_addr", SC.i18n.host_err);
						return;
					}
					var dp = Number(dpRaw);
					if (!dpRaw || !Number.isInteger(dp) || dp < 1 || dp > 65535) {
						failSrvField("pw_svd_d_port", SC.i18n.direct_err);
						return;
					}
				}

				var tlsBoxVisible = (document.getElementById("pw_svd_tls_box").style.display !== "none");
				var wantTls = !!IMPLICIT_TLS_PROTOS[proto] || (!!OPT_TLS_PROTOS[proto] && (tlsBoxVisible ? document.getElementById("pw_svd_tls").checked : (isEdit && sv.tls === "1")));
				var usePem = (document.getElementById("pw_svd_tls_mode").value !== "0");
				if (!isCustom && tlsBoxVisible && wantTls) {
					if (usePem) {
						var cPem = ((document.getElementById("pw_svd_tls_cert") || {}).value || "").trim();
						var kPem = ((document.getElementById("pw_svd_tls_key") || {}).value || "").trim();
						if (!cPem || !kPem) {
							failSrvField(!cPem ? "pw_svd_tls_cert" : "pw_svd_tls_key", SC.i18n.pem_err);
							return;
						}
					} else {
						var cPath = ((document.getElementById("pw_svd_tls_cert_file") || {}).value || "").trim();
						var kPath = ((document.getElementById("pw_svd_tls_key_file") || {}).value || "").trim();
						if (!cPath || !kPath) {
							failSrvField(!cPath ? "pw_svd_tls_cert_file" : "pw_svd_tls_key_file", SC.i18n.path_err);
							return;
						}
					}
				}

				showBoxErr("pw_svd_err", "");
				var bSave = document.getElementById("pw_svd_btn_save");
				var bApply = document.getElementById("pw_svd_btn_apply");
				var oSave = bSave ? bSave.textContent : "";
				var oApply = bApply ? bApply.textContent : "";
				if (bSave) bSave.disabled = true;
				if (bApply) bApply.disabled = true;
				if (applyNow && bApply) bApply.textContent = "⏳ " + SC.i18n.saving;
				else if (bSave) bSave.textContent = "⏳ " + SC.i18n.saving;

				var autoWrap = document.getElementById("pw_svd_auto_main_wrap");
				var autoMain = !!(autoWrap && autoWrap.style.display !== "none" && document.getElementById("pw_svd_auto_main").checked);

				var fd = new FormData();
				fd.append("id", sid);
				fd.append("enable", isEn ? "1" : "0");
				fd.append("auto_enable_main", autoMain ? "1" : "0");
				fd.append("remarks", rmk);
				if (!isCustom) {
					fd.append("protocol", proto);
					fd.append("port", String(pNum));
					fd.append("users", selUsers.join(","));
					if (hasInlineUser) {
						fd.append("create_user", "1");
						fd.append("new_username", newUname);
						fd.append("new_password", newUpass);
					}
					if (proto === "shadowsocks") {
						fd.append("method", document.getElementById("pw_svd_ss_method").value);
						fd.append("ss_password", ((document.getElementById("pw_svd_ss_pwd") || {}).value || "").trim());
					} else if (proto === "direct") {
						fd.append("d_protocol", document.getElementById("pw_svd_d_proto").value);
						fd.append("d_address", ((document.getElementById("pw_svd_d_addr") || {}).value || "").trim());
						fd.append("d_port", ((document.getElementById("pw_svd_d_port") || {}).value || "").trim());
					} else if (proto === "hysteria2") {
						var hyBbr = document.getElementById("pw_svd_hy2_bbr").checked;
						fd.append("hysteria2_ignore_client_bandwidth", hyBbr ? "1" : "0");
						if (!hyBbr) {
							fd.append("hysteria2_up_mbps", ((document.getElementById("pw_svd_hy2_up") || {}).value || "").trim());
							fd.append("hysteria2_down_mbps", ((document.getElementById("pw_svd_hy2_down") || {}).value || "").trim());
						}
						fd.append("hysteria2_obfs_password", ((document.getElementById("pw_svd_hy2_obfs") || {}).value || "").trim());
					}
					if (tlsBoxVisible) {
						fd.append("tls", wantTls ? "1" : "0");
						fd.append("tls_submitted", "1");
						fd.append("tls_use_pem", usePem ? "1" : "0");
						if (wantTls) {
							if (usePem) {
								fd.append("tls_certificate", document.getElementById("pw_svd_tls_cert").value);
								fd.append("tls_key", document.getElementById("pw_svd_tls_key").value);
							} else {
								fd.append("tls_certificateFile", document.getElementById("pw_svd_tls_cert_file").value);
								fd.append("tls_keyFile", document.getElementById("pw_svd_tls_key_file").value);
							}
						}
					}
					fd.append("firewall_allow", document.getElementById("pw_svd_fw_allow").checked ? "1" : "0");
					fd.append("accept_lan", document.getElementById("pw_svd_accept_lan").checked ? "1" : "0");
				}
				fd.append("log", document.getElementById("pw_svd_log").checked ? "1" : "0");
				fd.append("apply", applyNow ? "1" : "0");

				fetch(SC.save_srv_url, { method: "POST", body: fd, credentials: "same-origin" })
					.then(function(r) { return r.json(); })
					.then(function(res) {
						if (!res || !res.ok) {
							showBoxErr("pw_svd_err", (res && res.message) || SC.i18n.net_err);
							if (bSave) { bSave.disabled = false; bSave.textContent = oSave; }
							if (bApply) { bApply.disabled = false; bApply.textContent = oApply; }
							return;
						}
						window.pwCloseServerDrawer();
						if (window.pwToast) {
							window.pwToast("✓ " + (applyNow ? SC.i18n.srv_applied : (res.created ? SC.i18n.srv_created : SC.i18n.srv_saved)), "ok");
						}
						if (typeof window.pwClearFormDirty === "function") window.pwClearFormDirty();
						setTimeout(function() { window.location.reload(); }, 180);
					})
					.catch(function() {
						showBoxErr("pw_svd_err", SC.i18n.net_err);
						if (bSave) { bSave.disabled = false; bSave.textContent = oSave; }
						if (bApply) { bApply.disabled = false; bApply.textContent = oApply; }
					});
			};
		})();
		</script>]===]
	end
end


return api.return_map(m)
