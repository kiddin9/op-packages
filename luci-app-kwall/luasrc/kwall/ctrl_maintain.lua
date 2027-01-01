-- Copyright (C) 2018-2020 L-WRT Team
-- Copyright (C) 2021-2025 xiaorouji
-- Copyright (C) 2026 Openwrt-Passwall Organization
-- Copyright (C) 2026 kiddin9

local api = require "luci.kwall.api"
local appname = api.appname
local c_config = api.c_config
local uci, uci_get, uci_set, uci_foreach, uci_save = api.uci, api.uci_get_c, api.uci_set_c, api.uci_foreach_c, api.uci_save_c
local fs = api.fs
local http = require "luci.http"
local util = require "luci.util"
local i18n = require "luci.i18n"
local jsonc = require "luci.jsonc"
local jsonStringify = jsonc.stringify
local jsonParse = jsonc.parse
local luci = luci or {}; luci.sys = luci.sys or require("luci.sys")
local nixio = nixio or require("nixio")

local _C = require "luci.kwall.ctrl_common"
local http_write_json, http_write_json_ok, http_write_json_error, probe_sub_rule_lock, persist_uci_without_procd_reload, trigger_background_service_reload, clash_api_request, ipv4_to_u32, ipv4_in_cidr, ipv6_to_words, ipv6_in_cidr = _C.http_write_json, _C.http_write_json_ok, _C.http_write_json_error, _C.probe_sub_rule_lock, _C.persist_uci_without_procd_reload, _C.trigger_background_service_reload, _C.clash_api_request, _C.ipv4_to_u32, _C.ipv4_in_cidr, _C.ipv6_to_words, _C.ipv6_in_cidr

local M = {}

local ALLOWED_CLIENT_UPDATE_KEYS = {
	remarks = true, group = true, type = true, protocol = true, enabled = true,
}

local function update_config()
	local id = api.trim(http.formvalue("id") or "") -- Node id
	local data = http.formvalue("data") -- json new Data
	if id ~= "" and id:match("^[%w_%-]+$") and uci_get(id) and data then
		local data_t = jsonParse(data) or {}
		local wrote = false
		if next(data_t) then
			for k, v in pairs(data_t) do
				if ALLOWED_CLIENT_UPDATE_KEYS[k] and type(v) == "string" then
					uci_set(id, k, v)
					wrote = true
				end
			end
			if not wrote then
				http_write_json_error()
				return
			end
			if uci_get("@global[0]", "node") == id and uci_get(id, "protocol") == "_shunt" then
				if uci_get("@global[0]", "dns_mode") ~= "sing-box" then
					uci_set("@global[0]", "dns_mode", "sing-box")
					local cur_dm = uci_get("@global[0]", "v2ray_dns_mode")
					if not cur_dm or cur_dm == "" then
						uci_set("@global[0]", "v2ray_dns_mode", "doh")
					end
					if not uci_get("@global[0]", "remote_dns_doh") then
						uci_set("@global[0]", "remote_dns_doh", api.is_returnhome_mode() and "https://223.5.5.5/dns-query" or "https://cloudflare-dns.com/dns-query,1.1.1.1")
					end
				end
			end
			uci_set("@global[0]", "flush_set", "1")
			uci_save()
			http_write_json_ok()
			return
		end
	end
	http_write_json_error()
end

local function update_rules()
	local update = http.formvalue("update") or ""
	if update == "" then
		http_write_json_error({ message = "missing update target" })
		return
	end
	local rule_log_file = api.CACHE_PATH .. "/rule_manual.log"
	local rule_state_file = api.CACHE_PATH .. "/rule_manual.state"
	fs.mkdirr(api.CACHE_PATH)
	local is_locked, holder = probe_sub_rule_lock()
	if is_locked then
		if holder == "r" and fs.access(rule_log_file) then
			if not fs.access(rule_state_file) then
				fs.writefile(rule_state_file, "running|" .. tostring(os.time()))
			end
			http_write_json_ok()
			return
		end
		fs.writefile(rule_log_file, os.date("%Y-%m-%d %H:%M:%S: ") .. "节点订阅正在后台运行，本次规则更新跳过，请稍候再试。\n")
		fs.writefile(rule_state_file, "error|" .. tostring(os.time()))
		http_write_json_ok()
		return
	end
	fs.writefile(rule_log_file, os.date("%Y-%m-%d %H:%M:%S: ") .. "正在启动规则更新任务 (" .. update .. ")...\n")
	fs.writefile(rule_state_file, "starting|" .. tostring(os.time()))
	luci.sys.call("(lua /usr/share/kwall/rule_update.lua log " .. util.shellquote(update) .. " manual) </dev/null >/dev/null 2>&1 &")
	http_write_json_ok()
end

local function rule_update_status()
	local rule_log_file = api.CACHE_PATH .. "/rule_manual.log"
	local rule_state_file = api.CACHE_PATH .. "/rule_manual.state"
	local raw_state = fs.readfile(rule_state_file) or ""
	local state, ts = raw_state:match("^([%a_]+)|(%d+)")
	ts = tonumber(ts) or 0
	local is_locked = probe_sub_rule_lock()
	local running = false
	if state == "ok" or state == "warn" or state == "error" then
		running = false
	elseif state == "running" then
		if is_locked then
			running = true
		else
			local recheck = (fs.readfile(rule_state_file) or ""):match("^([%a_]+)|")
			if recheck == "ok" or recheck == "warn" or recheck == "error" then
				state = recheck
				running = false
			else
				state = "error"
				running = false
			end
		end
	elseif state == "starting" then
		if is_locked then
			state = "running"
			running = true
		elseif (os.time() - ts) <= 5 then
			running = true
		else
			local recheck = (fs.readfile(rule_state_file) or ""):match("^([%a_]+)|")
			if recheck and recheck ~= "starting" then
				state = recheck
				running = (recheck == "running" and is_locked) or false
			else
				state = "error"
				running = false
			end
		end
	else
		state = "idle"
		running = false
	end
	local log_txt = fs.readfile(rule_log_file) or ""
	http_write_json({ running = running, status = state, log = log_txt })
end

local ALLOWED_SERVER_UPDATE_KEYS = {
	enable = true, remarks = true, type = true, protocol = true, custom = true,
}

local function server_update_config()
	local id = api.trim(http.formvalue("id") or "") -- Node id
	local data = http.formvalue("data") -- json new Data
	if id ~= "" and id:match("^[%w_%-]+$") and api.uci_get_s(id) and data then
		local data_t = jsonParse(data) or {}
		local wrote = false
		if next(data_t) then
			for k, v in pairs(data_t) do
				if ALLOWED_SERVER_UPDATE_KEYS[k] and type(v) == "string" then
					api.uci_set_s(id, k, v)
					wrote = true
				end
			end
			if not wrote then
				http_write_json_error()
				return
			end
			api.uci_save_s()
			http_write_json_ok()
			return
		end
	end
	http_write_json_error()
end

local function persist_server_uci_without_procd_reload()
	uci:save(api.s_config)
	api.uci_save_s(true, false)
	return api.count_uci_changes(uci)
end

local function is_valid_uuid_v4_like(s)
	return type(s) == "string" and s:match("^[0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F]%-[0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F]%-[0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F]%-[0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F]%-[0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F]$") ~= nil
end

local function is_valid_b64_str(s)
	if type(s) ~= "string" or s == "" then return false end
	if api.datatypes and api.datatypes.base64 then
		return api.datatypes.base64(s) and true or false
	end
	return (#s % 4 == 0) and (s:match("^[A-Za-z0-9%+/]+=?=?$") ~= nil)
end

local function b64_decoded_bytes(raw)
	return api.base64_decoded_byte_len(raw)
end

local function check_srv_ss2022_psk(method, pwd)
	local ml = tostring(method or ""):lower()
	if not ml:find("^2022%-blake3%-") then return true end
	local need = ml:find("aes%-128", 1) and 16 or 32
	local s = api.trim(tostring(pwd or ""))
	if s == "" then return false, need end
	for part in s:gmatch("[^:]+") do
		if b64_decoded_bytes(part) ~= need then return false, need end
	end
	return true, need
end

local function save_server_user_quick()
	local s_cfg = api.s_config
	local raw_id = api.trim(http.formvalue("id") or "")
	local is_create = (raw_id == "")
	local sec = {}
	if not is_create then
		sec = (raw_id:match("^[%w_%-]+$")) and api.uci_get_s(raw_id) or nil
		if not sec or sec[".type"] ~= "user" then
			http_write_json({ ok = false, message = i18n.translate("Server user does not exist.") })
			return
		end
	end

	local username = api.trim(tostring(http.formvalue("username") or ""))
	if username == "" or #username > 64 or username:find("[%c%s:]") then
		http_write_json({ ok = false, message = i18n.translate("Username cannot be empty or contain spaces, colons (:), or control characters.") })
		return
	end

	local dup_user = false
	api.uci_foreach_s("user", function(u)
		if u[".name"] ~= raw_id and tostring(u.username or "") == username then
			dup_user = true
			return false
		end
	end)
	if dup_user then
		http_write_json({ ok = false, message = i18n.translate("This username already exists.") })
		return
	end

	local auth_token = tostring(http.formvalue("password") or "")
	if auth_token ~= "" and auth_token:find("%c") then
		http_write_json({ ok = false, message = i18n.translate("Password cannot contain control characters.") })
		return
	end

	local uuid = api.trim(tostring(http.formvalue("uuid") or ""))
	if uuid == "" then
		local gm = api.gen_crypto_material and api.gen_crypto_material("uuid", "") or nil
		uuid = (gm and gm.ok and gm.value) or api.gen_uuid()
	end
	if not is_valid_uuid_v4_like(uuid) then
		http_write_json({ ok = false, message = i18n.translate("Invalid UUID format.") })
		return
	end
	uuid = uuid:lower()

	local wg_pub = api.trim(tostring(http.formvalue("wireguard_public_key") or ""))
	local wg_priv = api.trim(tostring(http.formvalue("wireguard_private_key") or ""))
	local wg_psk = api.trim(tostring(http.formvalue("wireguard_pre_shared_key") or ""))
	for _, kv in ipairs({ wg_pub, wg_priv, wg_psk }) do
		if kv ~= "" and b64_decoded_bytes(kv) ~= 32 then
			http_write_json({ ok = false, message = i18n.translate("WireGuard key must be a valid 32-byte Base64 string.") })
			return
		end
	end

	local raw_aips = tostring(http.formvalue("allowed_ips") or "")
	local aip_list = {}
	for tok in raw_aips:gmatch("[^,%s\r\n]+") do
		local t = api.normalize_net_token(tok, "nospace")
		if t ~= "" then
			local ok_ip = (api.datatypes.ipmask4 and api.datatypes.ipmask4(t))
				or (api.datatypes.ipmask6 and api.datatypes.ipmask6(t))
				or (api.datatypes.ip4addr and api.datatypes.ip4addr(t))
				or (api.datatypes.ip6addr and api.datatypes.ip6addr(t))
			if not ok_ip then
				http_write_json({ ok = false, message = i18n.translatef("Invalid Allowed IPs entry: %s", t) })
				return
			end
			aip_list[#aip_list + 1] = t
		end
	end

	if not is_create then
		local pass_ref_srv, ss2022_bytes, wg_ref_srv = nil, nil, nil
		api.uci_foreach_s("server", function(sv)
			if sv.custom == "1" then return end
			local ulist = sv.users
			local hit = false
			if type(ulist) == "table" then
				for _, x in ipairs(ulist) do if x == raw_id then hit = true; break end end
			elseif type(ulist) == "string" then
				for x in ulist:gmatch("[^,%s]+") do if x == raw_id then hit = true; break end end
			end
			if not hit then return end
			local rmk = tostring(sv.remarks or sv[".name"])
			local p = tostring(sv.protocol or ""):lower()
			if p == "trojan" or p == "hysteria2" or p == "anytls" or p == "naive" then
				pass_ref_srv = pass_ref_srv or rmk
			elseif p == "shadowsocks" and tostring(sv.method or "none") ~= "none" then
				pass_ref_srv = pass_ref_srv or rmk
				local ml = tostring(sv.method or ""):lower()
				if ml:find("^2022%-blake3%-") then
					ss2022_bytes = ml:find("aes%-128", 1) and 16 or 32
				end
			elseif p == "wireguard" then
				wg_ref_srv = wg_ref_srv or rmk
			end
		end)
		if pass_ref_srv and api.trim(auth_token) == "" then
			http_write_json({ ok = false, message = i18n.translatef("Password cannot be empty because this user is authorized by server '%s'.", pass_ref_srv) })
			return
		end
		if ss2022_bytes and b64_decoded_bytes(auth_token) ~= ss2022_bytes then
			http_write_json({ ok = false, message = i18n.translatef("SS-2022 key must be valid Base64 of %d bytes.", ss2022_bytes) })
			return
		end
		if wg_ref_srv then
			if wg_pub == "" then
				http_write_json({ ok = false, message = i18n.translatef("WireGuard Public Key cannot be empty because this user is authorized by WireGuard server '%s'.", wg_ref_srv) })
				return
			end
			if #aip_list == 0 then
				http_write_json({ ok = false, message = i18n.translatef("WireGuard Allowed IPs cannot be empty because this user is authorized by WireGuard server '%s'.", wg_ref_srv) })
				return
			end
		end
	end

	local uid = raw_id
	if is_create then
		for _ = 1, 8 do
			local cand = "usr_" .. api.gen_random_char(6)
			if not api.uci_get_s(cand) then
				uid = cand
				break
			end
		end
		if uid == "" then uid = "usr_" .. api.gen_random_char(7) end
		uci:section(s_cfg, "user", uid, {
			username = username,
			uuid = uuid,
		})
	else
		if tostring(sec.username or "") ~= username then api.uci_set_s(uid, "username", username) end
		if tostring(sec.uuid or "") ~= uuid then api.uci_set_s(uid, "uuid", uuid) end
	end

	local function set_or_del_opt(opt, val)
		if val ~= "" then
			if tostring(sec[opt] or "") ~= val then api.uci_set_s(uid, opt, val) end
		elseif sec[opt] ~= nil then
			uci:delete(s_cfg, uid, opt)
		end
	end

	set_or_del_opt("password", auth_token)
	set_or_del_opt("wireguard_public_key", wg_pub)
	set_or_del_opt("wireguard_private_key", wg_priv)
	set_or_del_opt("wireguard_pre_shared_key", wg_psk)

	if #aip_list > 0 then
		api.uci_set_s(uid, "allowed_ips", aip_list)
	elseif sec.allowed_ips ~= nil then
		uci:delete(s_cfg, uid, "allowed_ips")
	end

	local apply_now = (http.formvalue("apply") == "1")
	local changes_cnt = persist_server_uci_without_procd_reload()
	local srv_on = (tostring(api.uci_get_s("global", "enable") or "0") == "1")
	local reloaded = false
	if apply_now and srv_on then
		luci.sys.call("(/etc/init.d/kwall_server restart) </dev/null >/dev/null 2>&1 &")
		reloaded = true
	end

	http_write_json({
		ok = true,
		created = is_create or nil,
		id = uid,
		username = username,
		uuid = uuid,
		reloaded = reloaded,
		uci_changes_count = changes_cnt,
	})
end

local QUICK_CREATE_SRV_PROTOS = {
	mixed = true, socks = true, http = true, shadowsocks = true,
	trojan = true, hysteria2 = true, anytls = true, direct = true,
}

local ALL_SRV_PROTOS = {
	mixed = true, socks = true, http = true, shadowsocks = true,
	trojan = true, hysteria2 = true, anytls = true, direct = true,
	vless = true, vmess = true, tuic = true, naive = true,
	wireguard = true, masque = true,
}

local USER_MANDATORY_SRV_PROTOS = {
	trojan = true, hysteria2 = true, anytls = true,
	vmess = true, vless = true, tuic = true, naive = true,
}

local USER_CAPABLE_SRV_PROTOS = {
	mixed = true, socks = true, http = true, shadowsocks = true,
	trojan = true, hysteria2 = true, anytls = true,
	vmess = true, vless = true, tuic = true, naive = true,
	wireguard = true, masque = true,
}

local IMPLICIT_TLS_SRV_PROTOS = {
	hysteria2 = true, anytls = true, tuic = true, naive = true, masque = true,
}

local OPTIONAL_TLS_SRV_PROTOS = {
	http = true, trojan = true, vmess = true, vless = true,
}

local function normalize_pem_for_uci(raw)
	local v = api.trim(tostring(raw or "")):gsub("\r\n", "\n"):gsub("\r", "\n"):gsub("[ \t]*\n[ \t]*", "\n"):gsub("\n+", "\n")
	if v == "" then return "" end
	return (v:gsub("\n", "\\n"))
end

local function save_server_quick()
	local s_cfg = api.s_config
	local raw_id = api.trim(http.formvalue("id") or "")
	local is_create = (raw_id == "")
	local sec = {}
	if not is_create then
		sec = (raw_id:match("^[%w_%-]+$")) and api.uci_get_s(raw_id) or nil
		if not sec or sec[".type"] ~= "server" then
			http_write_json({ ok = false, message = i18n.translate("Server instance does not exist.") })
			return
		end
	end

	local enable = (http.formvalue("enable") == "0") and "0" or "1"
	local auto_enable_main = (http.formvalue("auto_enable_main") == "1")
	local remarks = api.trim(tostring(http.formvalue("remarks") or ""))
	if remarks == "" then
		http_write_json({ ok = false, message = i18n.translate("Remark cannot be empty.") })
		return
	end

	local is_custom = (not is_create) and (tostring(sec.custom or "0") == "1")
	local proto = is_create
		and api.trim(tostring(http.formvalue("protocol") or "")):lower()
		or tostring(sec.protocol or ""):lower()

	if not is_custom then
		if is_create and not QUICK_CREATE_SRV_PROTOS[proto] then
			http_write_json({ ok = false, message = i18n.translate("Unsupported quick-create protocol.") })
			return
		elseif not is_create then
			local req_p = api.trim(tostring(http.formvalue("protocol") or "")):lower()
			if req_p ~= "" and QUICK_CREATE_SRV_PROTOS[proto] and QUICK_CREATE_SRV_PROTOS[req_p] then
				proto = req_p
			end
			if not ALL_SRV_PROTOS[proto] then
				http_write_json({ ok = false, message = i18n.translate("Unsupported quick-create protocol.") })
				return
			end
		end
	end

	local port_num = nil
	if not is_custom then
		port_num = tonumber(api.trim(tostring(http.formvalue("port") or "")))
		if not port_num or port_num ~= math.floor(port_num) or port_num < 1 or port_num > 65535 then
			http_write_json({ ok = false, message = i18n.translate("Listen Port is required (1-65535).") })
			return
		end
		if enable == "1" then
			local conflict_rmk = nil
			api.uci_foreach_s("server", function(sv)
				if sv[".name"] ~= raw_id and sv.enable ~= "0" and sv.custom ~= "1" and tonumber(sv.port) == port_num then
					conflict_rmk = sv.remarks or sv[".name"]
					return false
				end
			end)
			if conflict_rmk then
				http_write_json({ ok = false, message = i18n.translatef("Listen Port %s is already used by server instance '%s'.", tostring(port_num), conflict_rmk) })
				return
			end
		end
	end

	-- Parse selected users & optional inline new user creation (validated BEFORE any UCI write!)
	local final_users = {}
	local seen_u = {}
	if not is_custom and USER_CAPABLE_SRV_PROTOS[proto] then
		local raw_users = tostring(http.formvalue("users") or "")
		for uid in raw_users:gmatch("[^,%s]+") do
			if uid:match("^[%w_%-]+$") and not seen_u[uid] then
				local usec = api.uci_get_s(uid)
				if usec and usec[".type"] == "user" then
					seen_u[uid] = true
					final_users[#final_users + 1] = uid
				end
			end
		end
	end

	local ss_req_method = (proto == "shadowsocks") and api.trim(tostring(http.formvalue("method") or "2022-blake3-aes-128-gcm")) or ""
	if ss_req_method == "" and proto == "shadowsocks" then ss_req_method = "2022-blake3-aes-128-gcm" end

	local create_inline_user = (not is_custom) and (http.formvalue("create_user") == "1") and USER_CAPABLE_SRV_PROTOS[proto]
	local new_uname = api.trim(tostring(http.formvalue("new_username") or ""))
	local new_upass = tostring(http.formvalue("new_password") or "")
	if create_inline_user and new_uname ~= "" then
		if #new_uname > 64 or new_uname:find("[%c%s:]") then
			http_write_json({ ok = false, message = i18n.translate("Username cannot be empty or contain spaces, colons (:), or control characters.") })
			return
		end
		local u_dup = false
		api.uci_foreach_s("user", function(u)
			if tostring(u.username or "") == new_uname then u_dup = true; return false end
		end)
		if u_dup then
			http_write_json({ ok = false, message = i18n.translate("This username already exists.") })
			return
		end
		if new_upass ~= "" and new_upass:find("%c") then
			http_write_json({ ok = false, message = i18n.translate("Password cannot contain control characters.") })
			return
		end
		if (proto == "trojan" or proto == "hysteria2" or proto == "anytls" or proto == "tuic" or proto == "naive" or (proto == "shadowsocks" and ss_req_method ~= "none")) and api.trim(new_upass) == "" then
			http_write_json({ ok = false, message = i18n.translate("Password cannot be empty.") })
			return
		end
		if proto == "shadowsocks" and ss_req_method:lower():find("^2022%-blake3%-") then
			local ok_up, need_b = check_srv_ss2022_psk(ss_req_method, new_upass)
			if not ok_up then
				http_write_json({ ok = false, message = i18n.translatef("SS-2022 key must be valid Base64 of %d bytes.", need_b) })
				return
			end
		end
	else
		create_inline_user = false
	end

	if not is_custom and USER_MANDATORY_SRV_PROTOS[proto] and (#final_users == 0 and not create_inline_user) then
		http_write_json({ ok = false, message = i18n.translate("Please select at least one authorized user (or create a new user inline).") })
		return
	end

	if not is_custom and #final_users > 0 then
		for _, uid in ipairs(final_users) do
			local u = api.uci_get_s(uid) or {}
			local unm = tostring(u.username or uid)
			if proto == "trojan" or proto == "hysteria2" or proto == "anytls" or proto == "naive" then
				if api.trim(tostring(u.password or "")) == "" then
					http_write_json({ ok = false, message = i18n.translatef("Selected user '%s' has no password configured, which is required by %s.", unm, proto:upper()) })
					return
				end
			elseif proto == "shadowsocks" and ss_req_method ~= "none" then
				local upw = api.trim(tostring(u.password or ""))
				if upw == "" then
					http_write_json({ ok = false, message = i18n.translatef("Selected user '%s' has no password configured, which is required by %s.", unm, "Shadowsocks") })
					return
				end
				if ss_req_method:lower():find("^2022%-blake3%-") then
					local ok_u, need_b = check_srv_ss2022_psk(ss_req_method, upw)
					if not ok_u then
						http_write_json({ ok = false, message = i18n.translatef("Selected user '%s' password must be valid Base64 of %d bytes for SS-2022.", unm, need_b) })
						return
					end
				end
			end
		end
	end

	-- Protocol-specific validations
	local ss_method, ss_pwd = "", ""
	local d_proto, d_addr, d_port = "tcp,udp", "", nil
	local hy2_bbr, hy2_up, hy2_down, hy2_obfs_pw = "1", nil, nil, ""

	if not is_custom and proto == "shadowsocks" then
		ss_method = ss_req_method
		ss_pwd = api.trim(tostring(http.formvalue("ss_password") or ""))
		local is_2022 = (ss_method:lower():find("^2022%-blake3%-") ~= nil)
		if ss_method ~= "none" and ss_pwd == "" and (is_2022 or (#final_users == 0 and not create_inline_user)) then
			http_write_json({ ok = false, message = i18n.translate("Shadowsocks password/key cannot be empty.") })
			return
		end
		if ss_pwd:find("%c") then
			http_write_json({ ok = false, message = i18n.translate("Password cannot contain control characters.") })
			return
		end
		if ss_pwd ~= "" and is_2022 then
			local ok_k, need_b = check_srv_ss2022_psk(ss_method, ss_pwd)
			if not ok_k then
				http_write_json({ ok = false, message = i18n.translatef("SS-2022 key must be valid Base64 of %d bytes.", need_b) })
				return
			end
		end
	elseif not is_custom and proto == "direct" then
		local rdp = api.trim(tostring(http.formvalue("d_protocol") or "tcp,udp")):lower()
		if rdp == "tcp" or rdp == "udp" or rdp == "tcp,udp" then d_proto = rdp end
		d_addr = api.normalize_net_token(http.formvalue("d_address") or "", "nospace"):gsub("^%[", ""):gsub("%]$", "")
		local dp_n = tonumber(api.normalize_net_token(http.formvalue("d_port") or "", "port"))
		if d_addr == "" or not dp_n or dp_n ~= math.floor(dp_n) or dp_n < 1 or dp_n > 65535 then
			http_write_json({ ok = false, message = i18n.translate("Destination address and valid port (1-65535) are required for Direct forwarding.") })
			return
		end
		if not (api.datatypes.hostname(d_addr) or api.is_ip(d_addr)) then
			http_write_json({ ok = false, message = i18n.translate("Not valid domain name or IP, please re-enter!") })
			return
		end
		d_port = dp_n
	elseif not is_custom and proto == "hysteria2" then
		hy2_bbr = (http.formvalue("hysteria2_ignore_client_bandwidth") == "0") and "0" or "1"
		if hy2_bbr == "0" then
			hy2_up = tonumber(api.trim(tostring(http.formvalue("hysteria2_up_mbps") or "")))
			hy2_down = tonumber(api.trim(tostring(http.formvalue("hysteria2_down_mbps") or "")))
		end
		hy2_obfs_pw = api.trim(tostring(http.formvalue("hysteria2_obfs_password") or ""))
	end

	-- TLS validation (skipped when reality == "1" on existing advanced instance)
	local has_reality = (not is_create) and (tostring(sec.reality or "0") == "1")
	local want_tls = false
	if not is_custom then
		if IMPLICIT_TLS_SRV_PROTOS[proto] then
			want_tls = true
		elseif OPTIONAL_TLS_SRV_PROTOS[proto] then
			if http.formvalue("tls") ~= nil then
				want_tls = (http.formvalue("tls") == "1")
			elseif not is_create then
				want_tls = (tostring(sec.tls or "0") == "1")
			elseif proto == "trojan" then
				want_tls = true
			end
		end
	end

	local tls_use_pem = (http.formvalue("tls_use_pem") ~= "0") and "1" or "0"
	local tls_cert_pem, tls_key_pem, tls_cert_file, tls_key_file = "", "", "", ""
	local edit_tls_supplied = (http.formvalue("tls_submitted") == "1")
	if want_tls and not has_reality and (is_create or edit_tls_supplied) then
		if tls_use_pem == "1" then
			tls_cert_pem = normalize_pem_for_uci(http.formvalue("tls_certificate"))
			tls_key_pem = normalize_pem_for_uci(http.formvalue("tls_key"))
			if tls_cert_pem == "" or tls_key_pem == "" then
				http_write_json({ ok = false, message = i18n.translate("Certificate and Private key PEM can not be empty!") })
				return
			end
		else
			tls_cert_file = api.trim(tostring(http.formvalue("tls_certificateFile") or ""))
			tls_key_file = api.trim(tostring(http.formvalue("tls_keyFile") or ""))
			if tls_cert_file == "" or tls_key_file == "" then
				http_write_json({ ok = false, message = i18n.translate("Certificate and Private key path can not be empty!") })
				return
			end
			if not fs.access(tls_cert_file) or not fs.access(tls_key_file) then
				http_write_json({ ok = false, message = i18n.translate("Can't find this file!") })
				return
			end
		end
	end

	-- All validations passed! Perform atomic UCI writes now.
	local prev_srv_on = (tostring(api.uci_get_s("global", "enable") or "0") == "1")
	local prev_menu_vis = api.is_server_menu_visible()

	if create_inline_user then
		local gm = api.gen_crypto_material and api.gen_crypto_material("uuid", "") or nil
		local new_uuid = ((gm and gm.ok and gm.value) or api.gen_uuid()):lower()
		local nuid = ""
		for _ = 1, 8 do
			local cand = "usr_" .. api.gen_random_char(6)
			if not api.uci_get_s(cand) then nuid = cand; break end
		end
		if nuid == "" then nuid = "usr_" .. api.gen_random_char(7) end
		local u_init = { username = new_uname, uuid = new_uuid }
		if new_upass ~= "" then u_init.password = new_upass end
		uci:section(s_cfg, "user", nuid, u_init)
		final_users[#final_users + 1] = nuid
	end

	local sid = raw_id
	if is_create then
		for _ = 1, 8 do
			local cand = "srv_" .. api.gen_random_char(6)
			if not api.uci_get_s(cand) then sid = cand; break end
		end
		if sid == "" then sid = "srv_" .. api.gen_random_char(7) end
		uci:section(s_cfg, "server", sid, {
			enable = enable,
			remarks = remarks,
			type = "sing-box",
			protocol = proto,
			port = tostring(port_num),
		})
	else
		if tostring(sec.enable or "") ~= enable then api.uci_set_s(sid, "enable", enable) end
		if tostring(sec.remarks or "") ~= remarks then api.uci_set_s(sid, "remarks", remarks) end
		if tostring(sec.type or "") ~= "sing-box" then api.uci_set_s(sid, "type", "sing-box") end
		if not is_custom then
			if tostring(sec.protocol or "") ~= proto then api.uci_set_s(sid, "protocol", proto) end
			if tostring(sec.port or "") ~= tostring(port_num) then api.uci_set_s(sid, "port", tostring(port_num)) end
		end
	end

	local function srv_set_or_del(opt, val)
		if val ~= nil and val ~= "" then
			if tostring(sec[opt] or "") ~= tostring(val) then api.uci_set_s(sid, opt, tostring(val)) end
		elseif sec[opt] ~= nil then
			uci:delete(s_cfg, sid, opt)
		end
	end

	if not is_custom then
		if USER_CAPABLE_SRV_PROTOS[proto] then
			if #final_users > 0 then
				api.uci_set_s(sid, "users", final_users)
			elseif sec.users ~= nil then
				uci:delete(s_cfg, sid, "users")
			end
		end

		if proto == "shadowsocks" then
			srv_set_or_del("method", ss_method)
			srv_set_or_del("ss_password", ss_pwd)
		elseif proto == "direct" then
			srv_set_or_del("d_protocol", d_proto)
			srv_set_or_del("d_address", d_addr)
			srv_set_or_del("d_port", tostring(d_port))
		elseif proto == "hysteria2" then
			srv_set_or_del("hysteria2_ignore_client_bandwidth", (hy2_bbr == "1") and "1" or nil)
			srv_set_or_del("hysteria2_up_mbps", (hy2_bbr == "0" and hy2_up and hy2_up > 0) and tostring(math.floor(hy2_up)) or nil)
			srv_set_or_del("hysteria2_down_mbps", (hy2_bbr == "0" and hy2_down and hy2_down > 0) and tostring(math.floor(hy2_down)) or nil)
			if hy2_obfs_pw ~= "" then
				srv_set_or_del("hysteria2_obfs_type", "salamander")
				srv_set_or_del("hysteria2_obfs_password", hy2_obfs_pw)
			else
				srv_set_or_del("hysteria2_obfs_type", nil)
				srv_set_or_del("hysteria2_obfs_password", nil)
			end
		end

		if want_tls then
			srv_set_or_del("tls", "1")
			if not has_reality and (is_create or edit_tls_supplied) then
				if tls_use_pem == "1" then
					srv_set_or_del("tls_use_pem", "1")
					srv_set_or_del("tls_certificate", tls_cert_pem)
					srv_set_or_del("tls_key", tls_key_pem)
					srv_set_or_del("tls_certificateFile", nil)
					srv_set_or_del("tls_keyFile", nil)
				else
					srv_set_or_del("tls_use_pem", nil)
					srv_set_or_del("tls_certificateFile", tls_cert_file)
					srv_set_or_del("tls_keyFile", tls_key_file)
					srv_set_or_del("tls_certificate", nil)
					srv_set_or_del("tls_key", nil)
				end
			end
		elseif OPTIONAL_TLS_SRV_PROTOS[proto] and http.formvalue("tls") == "0" then
			srv_set_or_del("tls", nil)
		end

		local fw_allow = (http.formvalue("firewall_allow") == "1")
		if fw_allow then
			srv_set_or_del("firewall_allow", "1")
			local fw_src = api.trim(tostring(http.formvalue("firewall_allow_src") or tostring(sec.firewall_allow_src or "")))
			if fw_src ~= "" and fw_src ~= "wan" and (fw_src == "*" or fw_src:match("^[A-Za-z0-9_%-]+$")) then
				srv_set_or_del("firewall_allow_src", fw_src)
			elseif fw_src == "wan" then
				srv_set_or_del("firewall_allow_src", nil)
			end
		else
			srv_set_or_del("firewall_allow", nil)
			srv_set_or_del("firewall_allow_src", nil)
		end

		local acc_lan = (http.formvalue("accept_lan") == "1")
		srv_set_or_del("accept_lan", acc_lan and "1" or nil)
	end

	local log_on = (http.formvalue("log") == "1")
	srv_set_or_del("log", log_on and "1" or nil)

	if auto_enable_main and enable == "1" and tostring(api.uci_get_s("global", "enable") or "0") ~= "1" then
		if not api.uci_get_s("global") then
			uci:section(s_cfg, "global", "global", { enable = "1" })
		else
			api.uci_set_s("global", "enable", "1")
		end
	end

	local changes_cnt = persist_server_uci_without_procd_reload()
	local now_srv_on = (tostring(api.uci_get_s("global", "enable") or "0") == "1")
	local now_menu_vis = api.is_server_menu_visible()
	if now_menu_vis ~= prev_menu_vis then
		pcall(function() luci.sys.call("rm -rf /tmp/luci-modulecache /tmp/luci-indexcache* >/dev/null 2>&1") end)
	end

	local apply_now = (http.formvalue("apply") == "1")
	local reloaded = false
	if apply_now and (now_srv_on or prev_srv_on) then
		luci.sys.call("(/etc/init.d/kwall_server restart) </dev/null >/dev/null 2>&1 &")
		reloaded = true
	end

	http_write_json({
		ok = true,
		created = is_create or nil,
		id = sid,
		remarks = remarks,
		port = port_num,
		server_enabled = now_srv_on,
		reloaded = reloaded,
		uci_changes_count = changes_cnt,
	})
end

local function server_status()
	local e = {}
	local id = http.formvalue("id") or ""
	e.index = http.formvalue("index")
	e.status = id:match("^[%w_%-]+$") ~= nil and luci.sys.call(string.format("busybox pgrep -af '%s/bin/' 2>/dev/null | grep -q -F %s", appname .. "_server", util.shellquote("/" .. id .. ".json"))) == 0
	http_write_json(e)
end

local function server_log()
	local id = http.formvalue("id") or ""
	if not id:match("^[%w_%-]+$") then return end
	local f_file = api.S_TMP_PATH .. "/" .. id .. ".log"
	http.prepare_content("text/html; charset=utf-8")
	if fs.access(f_file) then
		local content = fs.readfile(f_file) or ""
		content = api.pcdata(content):gsub("\n", "<br />")
		http.write(content)
	else
		http.write(string.format("<script>alert(%q);window.close();</script>", i18n.translate("Not enabled log")))
	end
end

local function server_get_log()
	http.write(luci.sys.exec("[ -f '/tmp/log/kwall_server.log' ] && cat /tmp/log/kwall_server.log"))
end

local function server_clear_log()
	luci.sys.call("echo '' > /tmp/log/kwall_server.log")
end

local backup_files = {
	"/etc/config/kwall",
	"/etc/config/kwall_server",
	"/etc/kwall/rules/domains_excluded",
}
local legacy_backup_rule_files = {
	"block_host", "block_ip", "direct_host", "direct_ip", "proxy_host", "proxy_ip"
}

local SNAPSHOT_DIR = "/etc/kwall/snapshots"

local SNAPSHOT_MAX_KEEP = 5

local function has_meaningful_config()
	local has_any = false
	uci:foreach(c_config, "nodes", function(n)
		if n.protocol ~= "_shunt" and (api.has_valid_node_endpoint(n) or (n.protocol and n.protocol:find("^_"))) then
			has_any = true
			return false
		end
	end)
	if has_any then return true end
	uci:foreach(c_config, "subscribe_list", function(s)
		if s.url and s.url ~= "" then
			has_any = true
			return false
		end
	end)
	if has_any then return true end
	uci:foreach(c_config, "simple_shunt_rule", function()
		has_any = true
		return false
	end)
	return has_any
end

local function list_local_snapshots()
	local out = {}
	if not fs.access(SNAPSHOT_DIR) then return out end
	local iter = fs.dir(SNAPSHOT_DIR)
	if not iter then return out end
	for fname in iter do
		if fname:match("^snap_%d+_[%w_%-]+%.tar%.gz$") then
			local full = SNAPSHOT_DIR .. "/" .. fname
			local ts_str, reason = fname:match("^snap_(%d+)_([%w_%-]+)%.tar%.gz$")
			local ts = tonumber(ts_str) or (fs.stat(full, "mtime") or 0)
			local sz = fs.stat(full, "size") or 0
			out[#out + 1] = {
				name = fname,
				time = ts,
				date_str = os.date("%Y-%m-%d %H:%M:%S", ts),
				size = sz,
				reason = reason or "manual",
			}
		end
	end
	table.sort(out, function(a, b) return a.time > b.time end)
	return out
end

local function save_auto_snapshot(reason, force_even_empty)
	if not force_even_empty and not has_meaningful_config() then
		return nil
	end
	fs.mkdirr(SNAPSHOT_DIR)
	local safe_reason = tostring(reason or "auto"):gsub("[^%w_%-]", "_"):sub(1, 20)
	local ts = os.time()
	local snap_name = string.format("snap_%d_%s.tar.gz", ts, safe_reason)
	local snap_path = SNAPSHOT_DIR .. "/" .. snap_name
	local existing_files = {}
	for _, bf in ipairs(backup_files) do
		if fs.access(bf) then
			existing_files[#existing_files + 1] = util.shellquote(bf)
		end
	end
	if #existing_files == 0 then return nil end
	local version_file = "/tmp/kwall-version"
	local version = (api.get_version() or ""):match("^([^-]+)") or ""
	fs.writefile(version_file, version .. "\n")
	local rc = luci.sys.call("tar -czf " .. util.shellquote(snap_path) .. " " .. table.concat(existing_files, " ") .. " -C /tmp kwall-version >/dev/null 2>&1")
	api.remove(version_file)
	if rc ~= 0 or not fs.access(snap_path) then
		api.remove(snap_path)
		return nil
	end
	local snaps = list_local_snapshots()
	local manual_seen, auto_seen = 0, 0
	for i = 1, #snaps do
		local is_man = (snaps[i].reason == "manual")
		if is_man then
			manual_seen = manual_seen + 1
			if manual_seen > SNAPSHOT_MAX_KEEP then
				api.remove(SNAPSHOT_DIR .. "/" .. snaps[i].name)
			end
		else
			auto_seen = auto_seen + 1
			if auto_seen > SNAPSHOT_MAX_KEEP then
				api.remove(SNAPSHOT_DIR .. "/" .. snaps[i].name)
			end
		end
	end
	return snap_name
end

local function parse_uci_blocks(content)
	local blocks = {}
	local cur = nil
	for raw_line in tostring(content or ""):gsub("\r\n", "\n"):gmatch("[^\n]*") do
		local stype = raw_line:match("^%s*config%s+([%w_]+)")
		if stype then
			if cur then blocks[#blocks + 1] = cur end
			local sname = raw_line:match("^%s*config%s+[%w_]+%s+['\"]([^'\"]+)['\"]")
				or raw_line:match("^%s*config%s+[%w_]+%s+([%w_%-]+)")
			cur = { stype = stype, sname = sname or "", lines = { raw_line }, is_shunt_singleton = false }
		elseif cur then
			cur.lines[#cur.lines + 1] = raw_line
			if cur.stype == "nodes" and raw_line:match("option%s+protocol%s+['\"]_shunt['\"]") and raw_line:find("_shunt", 1, true) then
				cur.is_shunt_singleton = true
			end
			if cur.stype == "nodes" and raw_line:match("option%s+shunt_mode%s+['\"]simple['\"]") then
				cur.is_shunt_singleton = true
			end
		end
	end
	if cur then blocks[#blocks + 1] = cur end
	return blocks
end

local function extract_uci_block_option(b, opt_key)
	for _, ln in ipairs(b.lines or {}) do
		local v = ln:match("^%s*option%s+" .. opt_key .. "%s+['\"]?(.-)['\"]?%s*$")
		if v and v ~= "" then return v end
	end
	return nil
end

local function set_or_insert_uci_block_option(b, opt_key, new_val)
	if not b or type(b.lines) ~= "table" then return end
	local pat = "^(%s*option%s+" .. opt_key .. "%s+)['\"]?.-['\"]?%s*$"
	for i, ln in ipairs(b.lines) do
		local prefix = ln:match(pat)
		if prefix then
			if new_val == nil or new_val == "" then
				table.remove(b.lines, i)
			else
				b.lines[i] = prefix .. "'" .. tostring(new_val) .. "'"
			end
			return
		end
	end
	if new_val ~= nil and new_val ~= "" then
		b.lines[#b.lines + 1] = "\toption " .. opt_key .. " '" .. tostring(new_val) .. "'"
	end
end

local function classify_uci_block(b)
	if b.stype == "subscribe_list" then
		return "subscriptions"
	elseif b.stype == "nodes" then
		if b.is_shunt_singleton or b.sname == "simpleshunt" then
			return "shunt_rules"
		end
		local am = extract_uci_block_option(b, "add_mode")
		if am == "2" then
			return "subscriptions"
		end
		return "manual_nodes"
	elseif b.stype == "simple_shunt_rule" or b.stype == "lan_acl" then
		return "shunt_rules"
	else
		-- global, global_forwarding, global_subscribe, global_rules, global_singbox, global_other, socks
		return "dns_system"
	end
end

local function serialize_uci_blocks(blocks)
	local parts = {}
	for _, b in ipairs(blocks) do
		parts[#parts + 1] = table.concat(b.lines, "\n")
	end
	return table.concat(parts, "\n") .. "\n"
end

local function parse_mods_set(mods_str)
	if not mods_str or mods_str == "" or mods_str == "all" then
		return {
			manual_nodes = true,
			subscriptions = true,
			nodes_subs = true,
			shunt_rules = true,
			dns_system = true,
			server = true,
		}, true
	end
	local m = {}
	for tok in tostring(mods_str):gmatch("[^,%s]+") do
		m[tok] = true
	end
	-- Backward compatibility: legacy 'nodes_subs' expands to both manual_nodes & subscriptions
	if m.nodes_subs then
		m.manual_nodes = true
		m.subscriptions = true
	end
	if m.manual_nodes and m.subscriptions then
		m.nodes_subs = true
	end
	local is_all = (m.manual_nodes and m.subscriptions and m.shunt_rules and m.dns_system and m.server) and true or false
	return m, is_all
end

local function repair_dangling_node_pointers(out_blocks)
	local valid_nodes = {}
	local valid_socks = {}
	local has_simpleshunt = false
	local first_normal_id = nil
	local first_any_node_id = nil

	for _, b in ipairs(out_blocks) do
		if b.stype == "nodes" and b.sname ~= "" then
			local proto = extract_uci_block_option(b, "protocol") or ""
			valid_nodes[b.sname] = { protocol = proto }
			if b.is_shunt_singleton or b.sname == "simpleshunt" or proto == "_shunt" then
				has_simpleshunt = true
				if b.sname == "" then b.sname = "simpleshunt" end
			else
				if not first_any_node_id then first_any_node_id = b.sname end
				if not proto:find("^_") and not first_normal_id then
					first_normal_id = b.sname
				end
			end
		elseif b.stype == "socks" and b.sname ~= "" then
			valid_socks[b.sname] = true
		end
	end

	local repairs = {}
	local best_leaf = first_normal_id or first_any_node_id

	for _, b in ipairs(out_blocks) do
		if b.stype == "global" then
			local gn = extract_uci_block_option(b, "node")
			if gn and gn ~= "" and gn ~= "nil" and gn ~= "socks_failover" and not valid_nodes[gn] and not valid_socks[gn] then
				local fallback = nil
				if has_simpleshunt and valid_nodes["simpleshunt"] then
					fallback = "simpleshunt"
				elseif best_leaf then
					fallback = best_leaf
				end
				if fallback then
					set_or_insert_uci_block_option(b, "node", fallback)
					repairs.global_node = { from = gn, to = fallback }
				else
					set_or_insert_uci_block_option(b, "node", "nil")
					set_or_insert_uci_block_option(b, "enabled", "0")
					repairs.global_node = { from = gn, to = "disabled" }
				end
			end
		elseif b.stype == "nodes" and (b.is_shunt_singleton or b.sname == "simpleshunt") then
			local def_n = extract_uci_block_option(b, "default_node")
			if def_n and def_n ~= "" and not def_n:find("^_") and not valid_nodes[def_n] then
				local fb_def = best_leaf or "_direct"
				set_or_insert_uci_block_option(b, "default_node", fb_def)
				repairs.shunt_default_node = { from = def_n, to = fb_def }
			end
		elseif b.stype == "simple_shunt_rule" then
			local rn = extract_uci_block_option(b, "node")
			if rn and rn ~= "" and not rn:find("^_") and not valid_nodes[rn] then
				set_or_insert_uci_block_option(b, "node", "_default")
				repairs.repaired_rules_count = (repairs.repaired_rules_count or 0) + 1
			end
		end
	end
	return repairs
end

local SECRET_UCI_KEYS = {
	password = true, uuid = true, auth_str = true, hysteria2_auth_password = true,
	wireguard_secret_key = true, wireguard_private_key = true,
	wireguard_preshared_key = true, wireguard_preSharedKey = true, wireguard_pre_shared_key = true,
	warp_private_key = true, warp_auth_token = true, warp_license = true,
	masque_private_key = true, masque_auth_token = true, masque_license = true, masque_headers = true,
	masque_warp_private_key = true, reality_privateKey = true, reality_private_key = true,
	reality_publicKey = true, reality_shortId = true, hysteria2_obfs_password = true,
	shadowtls_password = true, encryption = true,
	ss_password = true, tls_key = true, ech_key = true, outbound_node_password = true,
	ssh_priv_key = true, ssh_priv_key_pp = true, tuic_uuid = true, tuic_password = true,
	webdav_password = true, webdav_user = true, webdav_url = true,
	custom_headers = true, info_url = true, custom_outbound_json = true, custom_override_json = true,
}

local function redact_uci_content(raw_text)
	local out = {}
	local cur_stype = ""
	for line in tostring(raw_text or ""):gsub("\r\n", "\n"):gmatch("[^\n]*") do
		local st = line:match("^%s*config%s+([%w_]+)")
		if st then cur_stype = st end
		local kw, opt_k = line:match("^%s*(option)%s+([%w_]+)%s+")
		if not opt_k then
			kw, opt_k = line:match("^%s*(list)%s+([%w_]+)%s+")
		end
		if opt_k and (SECRET_UCI_KEYS[opt_k] or (cur_stype == "subscribe_list" and (opt_k == "url" or opt_k == "info_url"))) then
			local indent = line:match("^(%s*)") or "\t"
			out[#out + 1] = indent .. kw .. " " .. opt_k .. " 'REDACTED'"
		else
			out[#out + 1] = line
		end
	end
	return table.concat(out, "\n") .. "\n"
end

local function count_non_empty_rule_lines(filepath)
	if not filepath or not fs.access(filepath) then return 0 end
	local cnt = 0
	for ln in (fs.readfile(filepath) or ""):gmatch("[^\r\n]+") do
		local s = api.trim(ln)
		if s ~= "" and s:sub(1, 1) ~= "#" then
			cnt = cnt + 1
		end
	end
	return cnt
end

local function build_backup_archive(mods_str, redact_secrets)
	local mods = parse_mods_set(mods_str)
	local date = os.date("%y%m%d%H%M")
	local stage_root = "/tmp/kwl_bk_build_" .. api.gen_random_char(6)
	local tar_file = stage_root .. ".tar.gz"
	api.remove(tar_file)
	fs.mkdirr(stage_root .. "/etc/config")
	fs.mkdirr(stage_root .. "/etc/kwall/rules")

	local version = (api.get_version() or ""):match("^([^-]+)") or ""
	fs.writefile(stage_root .. "/kwall-version", version .. "\n")

	local items_to_tar = { "kwall-version" }

	if fs.access("/etc/config/kwall") and (mods.manual_nodes or mods.subscriptions or mods.shunt_rules or mods.dns_system) then
		if mods.manual_nodes and mods.subscriptions and mods.shunt_rules and mods.dns_system and not redact_secrets then
			luci.sys.call("cp -f /etc/config/kwall " .. util.shellquote(stage_root .. "/etc/config/kwall"))
		else
			local raw_pw = fs.readfile("/etc/config/kwall") or ""
			local out_pw = raw_pw
			if not (mods.manual_nodes and mods.subscriptions and mods.shunt_rules and mods.dns_system) then
				local kept = {}
				for _, b in ipairs(parse_uci_blocks(raw_pw)) do
					if mods[classify_uci_block(b)] then
						kept[#kept + 1] = b
					end
				end
				out_pw = serialize_uci_blocks(kept)
			end
			if redact_secrets then
				out_pw = redact_uci_content(out_pw)
			end
			fs.writefile(stage_root .. "/etc/config/kwall", out_pw)
		end
		items_to_tar[#items_to_tar + 1] = "etc/config/kwall"
	end

	if mods.server and fs.access("/etc/config/kwall_server") then
		if redact_secrets then
			fs.writefile(stage_root .. "/etc/config/kwall_server", redact_uci_content(fs.readfile("/etc/config/kwall_server") or ""))
		else
			luci.sys.call("cp -f /etc/config/kwall_server " .. util.shellquote(stage_root .. "/etc/config/kwall_server"))
		end
		items_to_tar[#items_to_tar + 1] = "etc/config/kwall_server"
	end
	if redact_secrets then
		fs.writefile(stage_root .. "/kwall-redacted", "1\n")
		items_to_tar[#items_to_tar + 1] = "kwall-redacted"
	end

	if mods.shunt_rules then
		for _, bf in ipairs(backup_files) do
			if bf:find("^/etc/kwall/rules/") and fs.access(bf) then
				local rel = bf:sub(2)
				fs.writefile(stage_root .. "/" .. rel, fs.readfile(bf) or "")
				items_to_tar[#items_to_tar + 1] = rel
			end
		end
	end

	local tar_rc = luci.sys.call("tar -czf " .. util.shellquote(tar_file) .. " -C " .. util.shellquote(stage_root) .. " " .. table.concat(items_to_tar, " ") .. " >/dev/null 2>&1")
	api.remove(stage_root)
	if tar_rc ~= 0 or (tonumber(fs.stat(tar_file, "size") or 0) or 0) < 20 then
		api.remove(tar_file)
		return nil, nil, i18n.translate("Failed to build backup archive (check /tmp free space).")
	end

	local dl_name = "kwall-" .. date .. (redact_secrets and "-redacted-backup.tar.gz" or "-backup.tar.gz")
	return tar_file, dl_name, nil
end

local function is_safe_extracted_reg(path)
	local st = nixio.fs.lstat(path)
	return st ~= nil and st.type == "reg"
end

local function validate_uci_file_isolated(src_path, pkg_name)
	if not src_path or not fs.access(src_path) then return true, nil end
	local uci_bin = fs.access("/sbin/uci") and "/sbin/uci" or (fs.access("/usr/sbin/uci") and "/usr/sbin/uci" or nil)
	if not uci_bin then
		-- Fallback structural check when uci CLI is unavailable
		local raw = fs.readfile(src_path) or ""
		if raw == "" then return false, "Empty UCI configuration file" end
		return true, nil
	end
	local tmpdir = "/tmp/kwl_ucichk_" .. api.gen_random_char(8)
	fs.mkdirr(tmpdir)
	luci.sys.call("cp -f " .. util.shellquote(src_path) .. " " .. util.shellquote(tmpdir .. "/" .. pkg_name) .. " >/dev/null 2>&1")
	local out = luci.sys.exec(util.shellquote(uci_bin) .. " -c " .. util.shellquote(tmpdir) .. " show " .. util.shellquote(pkg_name) .. " >/dev/null 2>&1; echo $?") or ""
	local rc = tonumber(out:match("(%d+)%s*$")) or 1
	local err_msg = nil
	if rc ~= 0 then
		err_msg = api.trim(luci.sys.exec(util.shellquote(uci_bin) .. " -c " .. util.shellquote(tmpdir) .. " show " .. util.shellquote(pkg_name) .. " 2>&1 >/dev/null") or "")
		if err_msg == "" then err_msg = "UCI parse error (exit " .. tostring(rc) .. ")" end
	end
	api.remove(tmpdir)
	return (rc == 0), err_msg
end

local function inspect_extracted_dir(temp_dir)
	local summary = {
		version = "",
		nodes_count = 0,
		manual_nodes_count = 0,
		sub_nodes_count = 0,
		subs_count = 0,
		shunt_rules_count = 0,
		acl_count = 0,
		has_dns_system = false,
		has_rule_files = false,
		has_server = false,
	}
	if is_safe_extracted_reg(temp_dir .. "/kwall-version") then
		summary.version = api.trim(fs.readfile(temp_dir .. "/kwall-version") or "")
	end
	local pw_cfg = temp_dir .. "/etc/config/kwall"
	if is_safe_extracted_reg(pw_cfg) then
		local blocks = parse_uci_blocks(fs.readfile(pw_cfg) or "")
		for _, b in ipairs(blocks) do
			local cat = classify_uci_block(b)
			if b.stype == "nodes" and (cat == "manual_nodes" or cat == "subscriptions") then
				summary.nodes_count = summary.nodes_count + 1
				if cat == "manual_nodes" then
					summary.manual_nodes_count = summary.manual_nodes_count + 1
				else
					summary.sub_nodes_count = summary.sub_nodes_count + 1
				end
			elseif b.stype == "subscribe_list" then
				summary.subs_count = summary.subs_count + 1
			elseif b.stype == "simple_shunt_rule" then
				summary.shunt_rules_count = summary.shunt_rules_count + 1
			elseif b.stype == "lan_acl" then
				summary.acl_count = summary.acl_count + 1
			elseif cat == "dns_system" then
				summary.has_dns_system = true
			end
		end
	end
	for _, bf in ipairs(backup_files) do
		if bf:find("^/etc/kwall/rules/") and is_safe_extracted_reg(temp_dir .. bf) then
			summary.has_rule_files = true
			break
		end
	end
	if is_safe_extracted_reg(temp_dir .. "/etc/config/kwall_server") then
		summary.has_server = true
	end
	summary.is_redacted = is_safe_extracted_reg(temp_dir .. "/kwall-redacted")
	if not summary.is_redacted and is_safe_extracted_reg(pw_cfg) then
		local raw_bk = fs.readfile(pw_cfg) or ""
		if raw_bk:find("'REDACTED'", 1, true) then summary.is_redacted = true end
	end

	-- Compute non-sensitive Restore Preview Diff (counts + named item highlights) against current router state
	local extract_block_opt = extract_uci_block_option
	local cur_nodes, cur_subs, cur_shunt, cur_global = {}, {}, {}, {}
	local cur_nodes_cnt, cur_subs_cnt, cur_shunt_cnt = 0, 0, 0
	if fs.access("/etc/config/kwall") then
		for _, b in ipairs(parse_uci_blocks(fs.readfile("/etc/config/kwall") or "")) do
			local cat = classify_uci_block(b)
			local key = (b.sname ~= "" and b.sname) or api.md5_string(table.concat(b.lines, "\n"))
			local lbl = extract_block_opt(b, "remarks") or extract_block_opt(b, "remark") or b.sname or "item"
			if b.stype == "nodes" and (cat == "manual_nodes" or cat == "subscriptions") then
				cur_nodes[key] = lbl
				cur_nodes_cnt = cur_nodes_cnt + 1
			elseif b.stype == "subscribe_list" then
				cur_subs[key] = lbl
				cur_subs_cnt = cur_subs_cnt + 1
			elseif b.stype == "simple_shunt_rule" then
				cur_shunt[key] = lbl
				cur_shunt_cnt = cur_shunt_cnt + 1
			elseif b.stype == "global" then
				cur_global.dns_mode = extract_block_opt(b, "v2ray_dns_mode") or extract_block_opt(b, "dns_mode") or "doh"
				cur_global.fakedns = extract_block_opt(b, "remote_fakedns") or "0"
			elseif b.stype == "global_forwarding" then
				cur_global.engine = extract_block_opt(b, "proxy_engine") or "standard"
			end
		end
	end
	local bk_nodes, bk_subs, bk_shunt, bk_global = {}, {}, {}, {}
	if is_safe_extracted_reg(pw_cfg) then
		for _, b in ipairs(parse_uci_blocks(fs.readfile(pw_cfg) or "")) do
			local cat = classify_uci_block(b)
			local key = (b.sname ~= "" and b.sname) or api.md5_string(table.concat(b.lines, "\n"))
			local lbl = extract_block_opt(b, "remarks") or extract_block_opt(b, "remark") or b.sname or "item"
			if b.stype == "nodes" and (cat == "manual_nodes" or cat == "subscriptions") then bk_nodes[key] = lbl
			elseif b.stype == "subscribe_list" then bk_subs[key] = lbl
			elseif b.stype == "simple_shunt_rule" then bk_shunt[key] = lbl
			elseif b.stype == "global" then
				bk_global.dns_mode = extract_block_opt(b, "v2ray_dns_mode") or extract_block_opt(b, "dns_mode") or "doh"
				bk_global.fakedns = extract_block_opt(b, "remote_fakedns") or "0"
			elseif b.stype == "global_forwarding" then
				bk_global.engine = extract_block_opt(b, "proxy_engine") or "standard"
			end
		end
	end
	local diff_items = {}
	local function push_diff_item(op, cat_lbl, name_txt)
		if #diff_items < 10 and name_txt and name_txt ~= "" then
			diff_items[#diff_items + 1] = { op = op, cat = cat_lbl, label = tostring(name_txt):sub(1, 64) }
		end
	end
	local function set_diff_counts(cur_s, bk_s, cat_lbl, max_samples)
		local added, removed, kept = 0, 0, 0
		local add_s, rem_s = 0, 0
		for k, lbl in pairs(bk_s) do
			if cur_s[k] then
				kept = kept + 1
			else
				added = added + 1
				if add_s < max_samples then add_s = add_s + 1; push_diff_item("add", cat_lbl, lbl) end
			end
		end
		for k, lbl in pairs(cur_s) do
			if not bk_s[k] then
				removed = removed + 1
				if rem_s < max_samples then rem_s = rem_s + 1; push_diff_item("del", cat_lbl, lbl) end
			end
		end
		return added, removed, kept
	end
	local r_add, r_rem = set_diff_counts(cur_shunt, bk_shunt, i18n.translate("Shunt Rule"), 3)
	local s_add, s_rem = set_diff_counts(cur_subs, bk_subs, i18n.translate("Subscription"), 2)
	local n_add, n_rem, n_keep = set_diff_counts(cur_nodes, bk_nodes, i18n.translate("Node"), 3)
	if bk_global.dns_mode and cur_global.dns_mode and bk_global.dns_mode ~= "" and bk_global.dns_mode ~= cur_global.dns_mode then
		push_diff_item("mod", "DNS", cur_global.dns_mode .. " → " .. bk_global.dns_mode)
	end
	if bk_global.engine and cur_global.engine and bk_global.engine ~= cur_global.engine then
		push_diff_item("mod", i18n.translate("Engine"), cur_global.engine .. " → " .. bk_global.engine)
	end
	summary.diff_items = (#diff_items > 0) and diff_items or nil

	local ok_su, simple_util = pcall(require, "luci.kwall.util_simple_shunt")
	local cur_rule_lines, bk_rule_lines = 0, 0
	if ok_su and simple_util and simple_util.inspect_custom_rule_lists_ui then
		local ui_st = simple_util.inspect_custom_rule_lists_ui()
		cur_rule_lines = tonumber(ui_st and ui_st.user_total) or 0
	end
	local bk_is_migrated = is_safe_extracted_reg(temp_dir .. "/etc/kwall/rules/.builtin_migrated")
	for _, rname in ipairs(legacy_backup_rule_files) do
		local lbf = temp_dir .. "/etc/kwall/rules/" .. rname
		if is_safe_extracted_reg(lbf) then
			if not bk_is_migrated and ok_su and simple_util and simple_util.strip_builtin_custom_rule_lines then
				local cleaned = simple_util.strip_builtin_custom_rule_lines(rname, fs.readfile(lbf) or "")
				for ln in cleaned:gmatch("[^\r\n]+") do
					local s = api.trim(ln)
					if s ~= "" and s:sub(1, 1) ~= "#" then bk_rule_lines = bk_rule_lines + 1 end
				end
			else
				bk_rule_lines = bk_rule_lines + count_non_empty_rule_lines(lbf)
			end
		end
	end

	summary.diff = {
		cur_nodes = cur_nodes_cnt,
		nodes_added = n_add,
		nodes_removed = n_rem,
		nodes_kept = n_keep,
		cur_subs = cur_subs_cnt,
		subs_added = s_add,
		subs_removed = s_rem,
		cur_shunt = cur_shunt_cnt,
		shunt_added = r_add,
		shunt_removed = r_rem,
		cur_rule_lines = cur_rule_lines,
		bk_rule_lines = bk_rule_lines,
	}
	summary.uci_valid = true
	if is_safe_extracted_reg(pw_cfg) then
		local ok_u, err_u = validate_uci_file_isolated(pw_cfg, "kwall")
		if not ok_u then
			summary.uci_valid = false
			summary.uci_error = err_u
		end
	end
	if summary.uci_valid and is_safe_extracted_reg(temp_dir .. "/etc/config/kwall_server") then
		local ok_s, err_s = validate_uci_file_isolated(temp_dir .. "/etc/config/kwall_server", "kwall_server")
		if not ok_s then
			summary.uci_valid = false
			summary.uci_error = err_s
		end
	end
	return summary
end

local function apply_extracted_backup(temp_dir, mods_str, node_mode)
	if is_safe_extracted_reg(temp_dir .. "/etc/config/kwall") then
		local ok_u, err_u = validate_uci_file_isolated(temp_dir .. "/etc/config/kwall", "kwall")
		if not ok_u then
			api.log(" * UCI 配置预检未通过，已拦截还原：" .. tostring(err_u))
			error("UCI syntax error: " .. tostring(err_u))
		end
	end
	if is_safe_extracted_reg(temp_dir .. "/etc/config/kwall_server") then
		local ok_s, err_s = validate_uci_file_isolated(temp_dir .. "/etc/config/kwall_server", "kwall_server")
		if not ok_s then
			api.log(" * Server UCI 配置预检未通过，已拦截还原：" .. tostring(err_s))
			error("Server UCI syntax error: " .. tostring(err_s))
		end
	end
	save_auto_snapshot("pre_restore", false)
	uci:revert(c_config)
	uci:revert(api.s_config)

	local mods = parse_mods_set(mods_str)
	node_mode = (node_mode == "merge") and "merge" or "replace"

	local touched_client = false
	local touched_server = false
	local restore_report = {
		skipped_empty_cats = {},
		repairs = {},
	}
	local src_pw = temp_dir .. "/etc/config/kwall"
	local bk_has_rule_files = false
	for _, bf in ipairs(backup_files) do
		if bf:find("^/etc/kwall/rules/") and is_safe_extracted_reg(temp_dir .. bf) then
			bk_has_rule_files = true
			break
		end
	end

	if is_safe_extracted_reg(src_pw) and (mods.manual_nodes or mods.subscriptions or mods.shunt_rules or mods.dns_system) then
		local cur_blocks = parse_uci_blocks(fs.readfile("/etc/config/kwall") or "")
		local inc_blocks = parse_uci_blocks(fs.readfile(src_pw) or "")

		-- Empty-Category Overwrite Guard: count incoming & current blocks per category
		local inc_cnt = { manual_nodes = 0, subscriptions = 0, shunt_rules = 0, dns_system = 0 }
		local cur_cnt = { manual_nodes = 0, subscriptions = 0, shunt_rules = 0, dns_system = 0 }
		for _, ib in ipairs(inc_blocks) do
			local ic = classify_uci_block(ib)
			inc_cnt[ic] = (inc_cnt[ic] or 0) + 1
		end
		for _, cb in ipairs(cur_blocks) do
			local cc = classify_uci_block(cb)
			cur_cnt[cc] = (cur_cnt[cc] or 0) + 1
		end

		local eff_mods = {}
		for k, v in pairs(mods) do eff_mods[k] = v end
		for _, cat_k in ipairs({ "manual_nodes", "subscriptions", "shunt_rules", "dns_system" }) do
			if eff_mods[cat_k] and (inc_cnt[cat_k] or 0) == 0 and (cur_cnt[cat_k] or 0) > 0 then
				if not (cat_k == "shunt_rules" and bk_has_rule_files) then
					eff_mods[cat_k] = false
					restore_report.skipped_empty_cats[#restore_report.skipped_empty_cats + 1] = cat_k
				end
			end
		end

		local out_blocks = {}
		local existing_names = {}
		local is_node_cat = { manual_nodes = true, subscriptions = true }

		-- 1. Keep untouched/empty-guarded categories (and existing nodes/subs when merging)
		for _, cb in ipairs(cur_blocks) do
			local cat = classify_uci_block(cb)
			if not eff_mods[cat] then
				out_blocks[#out_blocks + 1] = cb
				if cb.sname ~= "" then existing_names[cb.sname] = true end
			elseif is_node_cat[cat] and node_mode == "merge" then
				out_blocks[#out_blocks + 1] = cb
				if cb.sname ~= "" then existing_names[cb.sname] = true end
			end
		end

		-- 2. Inject selected non-empty incoming categories
		for _, ib in ipairs(inc_blocks) do
			local cat = classify_uci_block(ib)
			if eff_mods[cat] then
				if is_node_cat[cat] and node_mode == "merge" then
					if ib.sname == "" or not existing_names[ib.sname] then
						out_blocks[#out_blocks + 1] = ib
						if ib.sname ~= "" then existing_names[ib.sname] = true end
					end
				else
					out_blocks[#out_blocks + 1] = ib
				end
			end
		end

		-- 3. Auto-repair dangling global node, simpleshunt default_node & shunt rule pointers
		restore_report.repairs = repair_dangling_node_pointers(out_blocks)
		fs.writefile("/etc/config/kwall", serialize_uci_blocks(out_blocks))
		touched_client = true
	end

	if mods.shunt_rules then
		fs.mkdirr("/etc/kwall/rules")
		local de_src = temp_dir .. "/etc/kwall/rules/domains_excluded"
		if is_safe_extracted_reg(de_src) then
			luci.sys.call("cp -f " .. util.shellquote(de_src) .. " /etc/kwall/rules/domains_excluded")
			touched_client = true
		end
		local has_legacy_rf = false
		for _, rname in ipairs(legacy_backup_rule_files) do
			local src = temp_dir .. "/etc/kwall/rules/" .. rname
			if is_safe_extracted_reg(src) then
				luci.sys.call("cp -f " .. util.shellquote(src) .. " " .. util.shellquote("/etc/kwall/rules/" .. rname))
				has_legacy_rf = true
			end
		end
		if has_legacy_rf then
			pcall(function() uci:load(c_config) end)
			local ok_su, simple_util = pcall(require, "luci.kwall.util_simple_shunt")
			if ok_su and simple_util and simple_util.migrate_custom_lists_to_simple_shunt then
				simple_util.migrate_custom_lists_to_simple_shunt(uci)
			end
			touched_client = true
		end
	end

	if mods.server and is_safe_extracted_reg(temp_dir .. "/etc/config/kwall_server") then
		luci.sys.call("cp -f " .. util.shellquote(temp_dir .. "/etc/config/kwall_server") .. " /etc/config/kwall_server")
		touched_server = true
	end

	if touched_client then
		api.log(" * KWall 备份还原成功…")
		api.log(" * 重启 KWall 服务中…\n")
		api.sh_uci_set(c_config, "@global[0]", "flush_set", "1", true)
		luci.sys.call('(/etc/init.d/kwall restart) </dev/null >/dev/null 2>&1 &')
	end
	if touched_server then
		luci.sys.call('(/etc/init.d/kwall_server restart) </dev/null >/dev/null 2>&1 &')
	end
	return touched_client or touched_server, restore_report
end

local function create_backup()
	local mods_str = http.formvalue("mods") or "all"
	local redact_secrets = (http.formvalue("redact") == "1")
	local out_file, dl_name, err = build_backup_archive(mods_str, redact_secrets)
	if not out_file then
		http.status(400, "Bad Request")
		http_write_json({ ok = false, message = err or "Backup failed" })
		return
	end
	http.header("Content-Disposition", "attachment; filename=" .. dl_name)
	http.header("X-Backup-Filename", dl_name)
	http.prepare_content("application/octet-stream")
	http.write(fs.readfile(out_file) or "")
	api.remove(out_file)
end

local function inspect_backup()
	local result = { status = "error", message = "unknown error" }
	local ok, err = pcall(function()
		local stage_token = api.trim(http.formvalue("stage_token") or "")
		local file_path

		if stage_token ~= "" and stage_token:match("^kwl_stage_[%w]+$") then
			file_path = "/tmp/" .. stage_token
			if not fs.access(file_path) then
				result = { status = "error", message = i18n.translate("Staged backup file expired, please select the file again.") }
				return
			end
		else
			local filename = http.formvalue("filename")
			local chunk = http.formvalue("chunk")
			local chunk_index = tonumber(http.formvalue("chunk_index") or "-1")
			local total_chunks = tonumber(http.formvalue("total_chunks") or "-1")
			if not filename or not chunk then
				result = { status = "error", message = "Missing upload chunk" }
				return
			end
			local MAX_BACKUP_BYTES = 8 * 1024 * 1024
			if not chunk_index or not total_chunks or chunk_index < 0 or total_chunks < 1 or total_chunks > 128 or chunk_index >= total_chunks or #chunk > 131072 then
				local bad_tok = http.formvalue("upload_id") or ""
				if bad_tok:match("^kwl_stage_[%w]+$") then api.remove("/tmp/" .. bad_tok) end
				result = { status = "error", message = i18n.translate("Archive file exceeds the maximum allowed compressed size limit.") }
				return
			end
			local token = http.formvalue("upload_id") or ""
			if not token:match("^kwl_stage_[%w]+$") then
				if chunk_index ~= 0 then
					result = { status = "error", message = "Invalid upload session token" }
					return
				end
				token = "kwl_stage_" .. api.gen_random_char(10)
			end
			file_path = "/tmp/" .. token
			local decoded = nixio.bin.b64decode(chunk)
			if not decoded then
				api.remove(file_path)
				result = { status = "error", message = "Base64 decode failed" }
				return
			end
			local cur_sz = (chunk_index == 0) and 0 or (tonumber(fs.stat(file_path, "size") or 0) or 0)
			if (cur_sz + #decoded) > MAX_BACKUP_BYTES then
				api.remove(file_path)
				result = { status = "error", message = i18n.translate("Archive file exceeds the maximum allowed compressed size limit.") }
				return
			end
			local fp = io.open(file_path, (chunk_index == 0) and "wb" or "ab")
			if not fp then
				result = { status = "error", message = "Failed to stage upload" }
				return
			end
			fp:write(decoded)
			fp:close()
			if chunk_index + 1 < total_chunks then
				result = { status = "chunk", stage_token = token }
				return
			end
			stage_token = token
		end

		local ok_tar, tar_err = api.verify_tar_gz_safe(file_path)
		if not ok_tar then
			api.remove(file_path)
			result = { status = "error", message = tar_err }
			return
		end
		local temp_dir = "/tmp/kwl_inspect_" .. api.gen_random_char(6)
		fs.mkdirr(temp_dir)
		local rc = luci.sys.call("tar -xzf " .. util.shellquote(file_path) .. " -C " .. util.shellquote(temp_dir) .. " >/dev/null 2>&1")
		if rc ~= 0 then
			api.remove(temp_dir)
			api.remove(file_path)
			result = { status = "error", message = i18n.translate("Invalid or corrupted KWall backup archive.") }
			return
		end

		local is_kwall_archive = fs.access(temp_dir .. "/kwall-version")
			or fs.access(temp_dir .. "/etc/config/kwall")
			or fs.access(temp_dir .. "/etc/config/kwall_server")
		local summary = inspect_extracted_dir(temp_dir)
		api.remove(temp_dir)
		if not is_kwall_archive and not summary.has_rule_files then
			api.remove(file_path)
			result = { status = "error", message = i18n.translate("Invalid or corrupted KWall backup archive.") }
			return
		end
		result = {
			status = "ready",
			stage_token = stage_token,
			summary = summary,
		}
	end)
	if not ok then
		result = { status = "error", message = tostring(err) }
	end
	http_write_json(result)
end

local function restore_backup()
	local mods_str = http.formvalue("mods") or ""
	local node_mode = http.formvalue("node_mode") or "replace"
	local stage_token = api.trim(http.formvalue("stage_token") or "")
	local result = { status = "error", message = "unknown error" }

	local ok, err = pcall(function()
		if stage_token == "" or not stage_token:match("^kwl_stage_[%w]+$") then
			result = { status = "error", message = i18n.translate("Please select a backup file first.") }
			return
		end
		local file_path = "/tmp/" .. stage_token
		if not fs.access(file_path) then
			result = { status = "error", message = i18n.translate("Staged backup file expired, please upload again.") }
			return
		end

		local ok_tar, tar_err = api.verify_tar_gz_safe(file_path)
		if not ok_tar then
			api.remove(file_path)
			result = { status = "error", message = tar_err }
			return
		end
		fs.mkdirr("/tmp/log"); luci.sys.call("echo '' > /tmp/log/kwall.log")
		api.log(" * KWall 备份文件校验通过…")
		local temp_dir = "/tmp/kwall_bak_" .. api.gen_random_char(5)
		fs.mkdirr(temp_dir)
		if luci.sys.call("tar -xzf " .. util.shellquote(file_path) .. " -C " .. util.shellquote(temp_dir) .. " >/dev/null 2>&1") == 0 then
			if fs.access(temp_dir .. "/kwall-version") then
				local ver = api.trim(fs.readfile(temp_dir .. "/kwall-version") or "")
				if ver ~= "" then
					api.log(" * 备份文件由 KWall " .. ver .. " 生成。")
				end
			end
			local prev_wd_url = uci_get("@global[0]", "webdav_url")
			local prev_wd_usr = uci_get("@global[0]", "webdav_user")
			local prev_wd_pwd = uci_get("@global[0]", "webdav_password")
			local prev_wd_dir = uci_get("@global[0]", "webdav_dir")
			local _, rep_info = apply_extracted_backup(temp_dir, mods_str, node_mode)
			local cur_wd = require("luci.model.uci").cursor()
			local wd_restored = false
			if prev_wd_url and prev_wd_url ~= "" then
				local now_u = cur_wd:get(c_config, "@global[0]", "webdav_url")
				if not now_u or now_u == "" or now_u == "REDACTED" then
					cur_wd:set(c_config, "@global[0]", "webdav_url", prev_wd_url)
					if prev_wd_usr and prev_wd_usr ~= "" then cur_wd:set(c_config, "@global[0]", "webdav_user", prev_wd_usr) end
					if prev_wd_pwd and prev_wd_pwd ~= "" then cur_wd:set(c_config, "@global[0]", "webdav_password", prev_wd_pwd) end
					if prev_wd_dir and prev_wd_dir ~= "" then cur_wd:set(c_config, "@global[0]", "webdav_dir", prev_wd_dir) end
					wd_restored = true
				end
			end
			if wd_restored then cur_wd:save(c_config); cur_wd:commit(c_config) end
			if api.migrate_legacy_configs then
				pcall(api.migrate_legacy_configs)
			end
			result = { status = "success", message = "Upload completed", report = rep_info }
		else
			api.log(" * KWall 备份文件解压失败，请重试！")
			result = { status = "error", message = "Decompression failed" }
		end
		api.remove(temp_dir)
		api.remove(file_path)
	end)
	if not ok then
		result = { status = "error", message = tostring(err) }
	end
	http_write_json(result)
end

local function snapshot_action()
	local act = api.trim(http.formvalue("act") or "list")
	if act == "list" then
		http_write_json({ ok = true, list = list_local_snapshots() })
		return
	elseif act == "create" then
		local name = save_auto_snapshot("manual", true)
		if not name then
			http_write_json({ ok = false, message = i18n.translate("Failed to create snapshot.") })
			return
		end
		http_write_json({ ok = true, name = name, list = list_local_snapshots() })
		return
	elseif act == "delete" then
		local name = api.trim(http.formvalue("name") or "")
		if name == "all" then
			for _, s in ipairs(list_local_snapshots()) do
				api.remove(SNAPSHOT_DIR .. "/" .. s.name)
			end
		elseif name:match("^snap_%d+_[%w_%-]+%.tar%.gz$") then
			api.remove(SNAPSHOT_DIR .. "/" .. name)
		end
		http_write_json({ ok = true, list = list_local_snapshots() })
		return
	elseif act == "stage" then
		-- Stage a local snapshot into /tmp/kwl_stage_* so user can selectively pick modules to restore!
		local name = api.trim(http.formvalue("name") or "")
		local full = SNAPSHOT_DIR .. "/" .. name
		if not name:match("^snap_%d+_[%w_%-]+%.tar%.gz$") or not fs.access(full) then
			http_write_json({ ok = false, message = i18n.translate("Snapshot not found.") })
			return
		end
		local ok_tar, tar_err = api.verify_tar_gz_safe(full)
		if not ok_tar then
			http_write_json({ ok = false, message = tar_err })
			return
		end
		local token = "kwl_stage_" .. api.gen_random_char(10)
		local stage_p = "/tmp/" .. token
		luci.sys.call("cp -f " .. util.shellquote(full) .. " " .. util.shellquote(stage_p))
		local temp_dir = "/tmp/kwl_snap_ins_" .. api.gen_random_char(5)
		fs.mkdirr(temp_dir)
		luci.sys.call("tar -xzf " .. util.shellquote(stage_p) .. " -C " .. util.shellquote(temp_dir) .. " >/dev/null 2>&1")
		local summary = inspect_extracted_dir(temp_dir)
		api.remove(temp_dir)
		http_write_json({ ok = true, status = "ready", stage_token = token, summary = summary })
		return
	end
	http_write_json({ ok = false, message = "Unknown action" })
end

local function reset_config()
	local type = http.formvalue("type")
	save_auto_snapshot("pre_reset_" .. tostring(type or "all"), false)
	if type == "client" then
		uci:revert(c_config)
		fs.mkdirr("/tmp/log"); luci.sys.call("echo '' > /tmp/log/kwall.log")
		luci.sys.call('/etc/init.d/kwall stop')
		if luci.sys.call('[ -s "/usr/share/kwall/0_default_config" ]') == 0 then
			luci.sys.call('cp -f /usr/share/kwall/0_default_config /etc/config/kwall')
			pcall(function()
				uci:unload(c_config)
				if api.finded_com("sing-box") then
					require("luci.kwall.util_simple_shunt").ensure_singleton_shunt()
				end
			end)
			fs.mkdirr("/etc/kwall/rules")
			for _, f in ipairs(legacy_backup_rule_files) do
				api.remove("/etc/kwall/rules/" .. f)
			end
			api.remove("/etc/kwall/rules/.builtin_migrated")
			luci.sys.call("cp -f /usr/share/kwall/rules/domains_excluded /etc/kwall/rules/domains_excluded")
			api.log(" * 恢复默认配置成功。")
		else
			api.log(" * 找不到默认配置文件，重置失败！")
		end
	elseif type == "server" then
		uci:revert(api.s_config)
		luci.sys.call("echo '' > /tmp/log/kwall_server.log")
		luci.sys.call('/etc/init.d/kwall_server stop')
		luci.sys.call("echo \"config global 'global'\" > /etc/config/kwall_server")
	end
end

local function hot_flush_runtime_caches()
	if uci_get("@global[0]", "enabled") ~= "1" then
		return false
	end
	if api.get_cache_var("ENABLED_DEFAULT_ACL") ~= "1" then
		return false
	end
	local _, dns_code = clash_api_request("POST", "/cache/dns/flush")
	if dns_code ~= 200 and dns_code ~= 204 then
		return false
	end
	clash_api_request("POST", "/cache/fakeip/flush")
	-- Flush only dynamic DNS-populated runtime sets; preserve WAN/LAN/VPS/static chnroute & device ACL sets
	api.flush_dynamic_nftsets(true)
	return true
end

local function flush_set()
	local redirect = http.formvalue("redirect") or "0"
	local reload = http.formvalue("reload") or "0"
	local ajax = http.formvalue("ajax") or "0"
	if ajax == "1" then
		if reload == "1" and hot_flush_runtime_caches() then
			http_write_json({ status = 0, ok = true, mode = "hot" })
			return
		end
		uci_set('@global[0]', "flush_set", "1")
		uci_save(true)
		if reload == "1" and uci_get("@global[0]", "enabled") == "1" then
			luci.sys.call("(/etc/init.d/kwall restart) </dev/null >/dev/null 2>&1 &")
		end
		http_write_json({ status = 0, ok = true, mode = "reload" })
		return
	end
	if reload == "1" then
		uci_set('@global[0]', "flush_set", "1")
		uci_save(true, true)
	else
		api.sh_uci_set(c_config, "@global[0]", "flush_set", "1", true)
	end
	if redirect == "1" then
		local ref = (http.getenv("HTTP_REFERER") or ""):gsub("[\r\n]", "")
		local ref_path = ref:match("^https?://[^/]+(/.*)$") or ref
		if ref_path ~= "" and ref_path:sub(1, 1) == "/" and ref_path:sub(2, 2) ~= "/"
			and ref_path:find("/" .. appname, 1, true) and not ref_path:find("/" .. appname .. "/log", 1, true) then
			http.redirect(ref_path)
		else
			http.redirect(api.url("settings"))
		end
	end
end

M.update_config = update_config
M.update_rules = update_rules

local function domain_matches_rule_token(q_dom, tok)
	tok = api.trim(tostring(tok or ""))
	if tok == "" or tok:sub(1, 1) == "#" or tok:find("^geosite[/:]") or tok:find("^rule%-set:") or tok:find("^rs:") then
		return nil
	end
	local low = tok:lower()
	if low:find("^full:") then
		local d = api.trim(low:sub(6)):gsub("^%.+", "")
		if q_dom == d then return "full:" .. d end
	elseif low:find("^keyword:") then
		local kw = api.trim(low:sub(9))
		if kw ~= "" and q_dom:find(kw, 1, true) then return "keyword:" .. kw end
	elseif low:find("^regexp:") then
		return nil
	else
		local d = low:gsub("^domain:", ""):gsub("^%.+", "")
		if q_dom == d or (q_dom:sub(-(#d + 1)) == ("." .. d)) then
			return d
		end
	end
	return nil
end

local function resolve_local_srs_file(ident)
	local cat, name = tostring(ident or ""):match("^(geo[a-z]+)[/:](.+)$")
	if not cat or not name then return nil, nil, nil end
	local safe = name:gsub("[^%w%.%_%-!@]", "_")
	local p1 = "/etc/kwall/rules_cache/" .. cat .. "_" .. safe .. ".srs"
	if (fs.stat(p1, "size") or 0) > 0 then
		return p1, cat, name
	end
	local p2 = "/usr/share/sing-box/" .. cat .. "-" .. safe .. ".srs"
	if (fs.stat(p2, "size") or 0) > 0 then
		return p2, cat, name
	end
	return nil, cat, name
end

local function fetch_srs_on_demand(ident)
	local cat, name = tostring(ident or ""):match("^(geo[a-z]+)[/:](.+)$")
	if not cat or not name or not name:match("^[%w!@%.%_%-]+$") then
		return nil, "Invalid rule-set identifier"
	end
	local safe = name:gsub("[^%w%.%_%-!@]", "_")
	fs.mkdirr("/etc/kwall/rules_cache")
	local dst = "/etc/kwall/rules_cache/" .. cat .. "_" .. safe .. ".srs"
	local tmp = dst .. ".tmp." .. tostring(nixio.getpid() or os.time()) .. "_" .. api.gen_random_char(4)
	local urls = {}
	local raw_gh = string.format("https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo/%s/%s.srs", cat, name)
	local jsd = string.format("https://testingcf.jsdelivr.net/gh/MetaCubeX/meta-rules-dat@sing/geo/%s/%s.srs", cat, name)
	local ghp = "https://gh-proxy.org/" .. raw_gh
	if api.is_returnhome_mode() then
		urls = { raw_gh, jsd, ghp }
	else
		urls = { jsd, ghp, raw_gh }
	end
	local socks_srv = api.get_cache_var("GLOBAL_SOCKS_server")
	for _, u in ipairs(urls) do
		local cmd
		if socks_srv and socks_srv ~= "" and u == raw_gh then
			cmd = string.format("curl -fsSL --connect-timeout 6 --max-time 20 -x %s %s -o %s >/dev/null 2>&1",
				util.shellquote("socks5h://" .. socks_srv), util.shellquote(u), util.shellquote(tmp))
		else
			cmd = string.format("curl -fsSL --connect-timeout 6 --max-time 20 %s -o %s >/dev/null 2>&1",
				util.shellquote(u), util.shellquote(tmp))
		end
		if luci.sys.call(cmd) == 0 and api.validate_srs_or_json_ruleset and api.validate_srs_or_json_ruleset(tmp, "binary") then
			os.rename(tmp, dst)
			return dst, nil
		end
		pcall(fs.remove, tmp)
	end
	pcall(fs.remove, tmp)
	return nil, i18n.translate("Download failed across mirrors; check network or proxy status.")
end

local function srs_inspector()
	local simple_util = require "luci.kwall.util_simple_shunt"
	local action = api.trim(http.formvalue("action") or "catalog")
	local sb_bin = api.finded_com("sing-box")

	local shunt_refs = {}
	local shunt_rules_list = {}
	uci_foreach("simple_shunt_rule", function(r)
		local rid = r[".name"] or ""
		if rid == "" or rid:find("^spl_dev_") then return end
		local rmk = r.remarks or rid
		local en = (r.enabled ~= "0")
		shunt_rules_list[#shunt_rules_list + 1] = {
			id = rid,
			remarks = rmk,
			enabled = en,
			node = r.node or "_default",
		}
		for _, rs in ipairs(simple_util.to_array(r.rule_sets)) do
			local k = api.trim(rs):gsub(":", "/"):lower()
			shunt_refs[k] = shunt_refs[k] or {}
			shunt_refs[k][#shunt_refs[k] + 1] = { id = rid, remarks = rmk, enabled = en }
		end
		for _, rsu in ipairs(simple_util.to_array(r.rule_set_urls)) do
			local k = api.trim(rsu):gsub(":", "/"):lower()
			shunt_refs[k] = shunt_refs[k] or {}
			shunt_refs[k][#shunt_refs[k] + 1] = { id = rid, remarks = rmk, enabled = en }
		end
	end)

	local function scan_orphan_rules_cache()
		local orphans = {}
		local total_bytes = 0
		local cache_dir = "/etc/kwall/rules_cache"
		local iter = fs.dir(cache_dir)
		if type(iter) ~= "function" then
			return orphans, 0
		end
		-- Collect geosite:<tag> and geoip:<tag> references from user custom lists & simple_shunt_rule inline domains/ip_cidrs
		local active_geosite_tags = { cn = true }
		local active_geoip_tags = { cn = true, private = true }
		local active_clash_stems = {}
		uci_foreach("simple_shunt_rule", function(r)
			for _, dtok in ipairs(simple_util.to_array(r.domains)) do
				local tag = tostring(dtok or ""):match("^%s*geosite[/:]([%w!@%.%_%-]+)")
				if tag then active_geosite_tags[tag:lower()] = true end
			end
			for _, itok in ipairs(simple_util.to_array(r.ip_cidrs)) do
				local tag = tostring(itok or ""):match("^%s*geoip[/:]([%w!@%.%_%-]+)")
				if tag then active_geoip_tags[tag:lower()] = true end
			end
			for _, rsu in ipairs(simple_util.to_array(r.rule_set_urls)) do
				local cu = api.trim(rsu)
				if cu ~= "" then
					local dg = (api.md5_string and api.md5_string(cu)) or cu:gsub("[^%w]", "_"):sub(-24)
					active_clash_stems["clash_rs_" .. dg:sub(1, 16)] = true
				end
			end
		end)

		for fn in iter do
			if fn ~= "." and fn ~= ".." and fn ~= "manifest.json" then
				local full = cache_dir .. "/" .. fn
				local st = fs.lstat and fs.lstat(full) or fs.stat(full)
				if st and st.type == "reg" then
					local is_orphan = false
					local cat, rest = fn:match("^(geo[a-z]+)_(.+)%.srs$")
					if cat and rest then
						local ident_low = (cat .. "/" .. rest):lower()
						local rest_low = rest:lower()
						local protected = (cat == "geosite" and active_geosite_tags[rest_low])
							or (cat == "geoip" and active_geoip_tags[rest_low])
							or (shunt_refs[ident_low] and #shunt_refs[ident_low] > 0)
						if not protected then
							is_orphan = true
						end
					else
						local cstem = fn:match("^(clash_rs_[0-9a-fA-F_]+)%.srs$") or fn:match("^(clash_rs_[0-9a-fA-F_]+)%.json$")
						if cstem and not active_clash_stems[cstem] then
							is_orphan = true
						end
					end
					if is_orphan then
						local sz = tonumber(st.size) or 0
						total_bytes = total_bytes + sz
						orphans[#orphans + 1] = { name = fn, path = full, size = sz }
					end
				end
			end
		end
		table.sort(orphans, function(a, b) return a.name < b.name end)
		return orphans, total_bytes
	end

	if action == "clean_orphans" then
		local orphans = scan_orphan_rules_cache()
		local deleted = {}
		local freed = 0
		for _, it in ipairs(orphans) do
			pcall(fs.remove, it.path)
			if not fs.access(it.path) then
				deleted[#deleted + 1] = it.name
				freed = freed + it.size
			end
		end
		-- Prune dead entries in /etc/kwall/rules_cache/manifest.json if present
		local mf_path = "/etc/kwall/rules_cache/manifest.json"
		if fs.access(mf_path) then
			local ok_m, mf = pcall(jsonParse, fs.readfile(mf_path) or "")
			if ok_m and type(mf) == "table" then
				local live_urls = {}
				uci_foreach("simple_shunt_rule", function(r)
					for _, rsu in ipairs(simple_util.to_array(r.rule_set_urls)) do
						live_urls[api.trim(rsu)] = true
					end
				end)
				local dirty = false
				for k in pairs(mf) do
					if not live_urls[k] then
						mf[k] = nil
						dirty = true
					end
				end
				if dirty then
					fs.writefile(mf_path, jsonStringify(mf) or "{}")
				end
			end
		end
		http_write_json({
			ok = true,
			deleted_count = #deleted,
			freed_bytes = freed,
			deleted_files = deleted,
		})
		return
	end

	if action == "catalog" then
		local cat_map = {}
		local items = {}
		for _, it in ipairs(simple_util.SIMPLE_RULE_SETS or {}) do
			cat_map[it.key:lower()] = it
			local fpath = resolve_local_srs_file(it.key)
			local st = fpath and fs.stat(fpath) or nil
			items[#items + 1] = {
				key = it.key,
				label = i18n.translate(it.label),
				group = i18n.translate(it.group),
				cached = (st ~= nil and (st.size or 0) > 0),
				size = st and st.size or 0,
				refs = shunt_refs[it.key:lower()] or {},
			}
		end
		-- Also discover any extra cached .srs files in /etc/kwall/rules_cache/
		local cache_iter = fs.dir("/etc/kwall/rules_cache")
		if type(cache_iter) == "function" then
			for fn in cache_iter do
				local cat, rest = fn:match("^(geo[a-z]+)_(.+)%.srs$")
				if cat and rest then
					local ident = cat .. "/" .. rest
					if not cat_map[ident:lower()] then
						local st = fs.stat("/etc/kwall/rules_cache/" .. fn)
						if st and (st.size or 0) > 0 then
							items[#items + 1] = {
								key = ident,
								label = ident .. " (" .. i18n.translate("Cached") .. ")",
								group = i18n.translate("Custom Cached .srs"),
								cached = true,
								size = st.size,
								refs = shunt_refs[ident:lower()] or {},
							}
						end
					end
				end
			end
		end
		local stocks = {}
		for _, sf in ipairs({
			{ key = "stock:gfwlist", path = "/usr/share/kwall/rules/gfwlist", label = i18n.translate("GFW List (gfwlist)") },
			{ key = "stock:chnlist", path = "/usr/share/kwall/rules/chnlist", label = i18n.translate("China Domains (chnlist)") },
			{ key = "stock:chnroute", path = "/usr/share/kwall/rules/chnroute", label = i18n.translate("China IPv4 (chnroute)") },
			{ key = "stock:chnroute6", path = "/usr/share/kwall/rules/chnroute6", label = i18n.translate("China IPv6 (chnroute6)") },
		}) do
			local st = fs.stat(sf.path)
			if st and (st.size or 0) > 0 then
				stocks[#stocks + 1] = { key = sf.key, label = sf.label, size = st.size }
			end
		end
		local orphans, orphan_bytes = scan_orphan_rules_cache()
		http_write_json({
			ok = true,
			has_singbox = (sb_bin ~= nil),
			items = items,
			stocks = stocks,
			shunt_rules = shunt_rules_list,
			orphan_count = #orphans,
			orphan_bytes = orphan_bytes,
		})
		return
	end

	if action == "bind_rule" then
		local rule_id = api.trim(http.formvalue("rule_id") or "")
		local rs_key = api.trim(http.formvalue("rs_key") or ""):gsub(":", "/")
		if not rule_id:match("^[%w_%-]+$") or not rs_key:match("^geo[a-z]+/[%w!@%.%_%-]+$") then
			http_write_json({ ok = false, message = "Invalid parameters" })
			return
		end
		local rsec = uci_get(rule_id)
		if not rsec or rsec[".type"] ~= "simple_shunt_rule" then
			http_write_json({ ok = false, message = "Shunt rule not found" })
			return
		end
		local cur_list = simple_util.to_array(rsec.rule_sets)
		for _, existing in ipairs(cur_list) do
			if api.trim(existing):gsub(":", "/"):lower() == rs_key:lower() then
				http_write_json({ ok = true, already = true, message = i18n.translate("Already included in this shunt rule.") })
				return
			end
		end
		cur_list[#cur_list + 1] = rs_key
		uci_set(rule_id, "rule_sets", cur_list)
		persist_uci_without_procd_reload()
		trigger_background_service_reload()
		http_write_json({
			ok = true,
			message = string.format("%s → [%s]", rs_key, rsec.remarks or rule_id),
		})
		return
	end

	if action == "extract" then
		local target = api.trim(http.formvalue("target") or ""):gsub("^geosite:", "geosite/"):gsub("^geoip:", "geoip/")
		local kw = api.trim(http.formvalue("filter") or ""):lower()
		local allow_dl = (http.formvalue("download") == "1")
		local limit = 500
		local entries = {}
		local total_cnt, matched_cnt = 0, 0
		local type_counts = { domain = 0, domain_suffix = 0, domain_keyword = 0, domain_regex = 0, ip_cidr = 0 }

		if target:find("^stock:") then
			local sname = target:sub(7)
			local allowed_stock = { gfwlist = true, chnlist = true, chnroute = true, chnroute6 = true }
			if not allowed_stock[sname] then
				http_write_json({ ok = false, message = "Unknown stock list" })
				return
			end
			local fpath = "/usr/share/kwall/rules/" .. sname
			local fh = io.open(fpath, "r")
			if not fh then
				http_write_json({ ok = false, message = "Rule file missing" })
				return
			end
			local is_ip_file = (sname == "chnroute" or sname == "chnroute6")
			for line in fh:lines() do
				local s = api.trim(line)
				if s ~= "" and s:sub(1, 1) ~= "#" then
					total_cnt = total_cnt + 1
					if is_ip_file then type_counts.ip_cidr = type_counts.ip_cidr + 1 else type_counts.domain_suffix = type_counts.domain_suffix + 1 end
					if kw == "" or s:lower():find(kw, 1, true) then
						matched_cnt = matched_cnt + 1
						if #entries < limit then
							entries[#entries + 1] = (is_ip_file and "ip_cidr: " or "domain_suffix: ") .. s
						end
					end
				end
			end
			fh:close()
			http_write_json({
				ok = true,
				target = target,
				total = total_cnt,
				matched = matched_cnt,
				truncated = (matched_cnt > #entries),
				type_counts = type_counts,
				entries = entries,
				refs = {},
			})
			return
		end

		if not sb_bin then
			http_write_json({ ok = false, message = i18n.translate("Sing-Box binary not found; cannot decompile .srs rule-sets.") })
			return
		end

		local srs_path, cat, name = resolve_local_srs_file(target)
		if not srs_path then
			if allow_dl and cat and name then
				local dl_path, dl_err = fetch_srs_on_demand(cat .. "/" .. name)
				if not dl_path then
					http_write_json({ ok = false, need_download = true, message = dl_err })
					return
				end
				srs_path = dl_path
			else
				http_write_json({
					ok = false,
					need_download = (cat ~= nil and name ~= nil),
					message = i18n.translate("Rule-set .srs is not cached locally yet. Click 'Fetch & Inspect' to download and decompile it."),
				})
				return
			end
		end

		local tmp_json = api.TMP_PATH .. "/srs_inspect_" .. tostring(nixio.getpid()) .. ".json"
		local rc = luci.sys.call(string.format("%s rule-set decompile %s -o %s >/dev/null 2>&1",
			util.shellquote(sb_bin), util.shellquote(srs_path), util.shellquote(tmp_json)))
		if rc ~= 0 or not fs.access(tmp_json) then
			pcall(fs.remove, tmp_json)
			http_write_json({ ok = false, message = i18n.translate("Failed to decompile .srs file.") })
			return
		end

		local jsize = fs.stat(tmp_json, "size") or 0
		if jsize > 0 and jsize <= 2200000 then
			local parsed = jsonParse(fs.readfile(tmp_json) or "")
			pcall(fs.remove, tmp_json)
			if parsed and type(parsed.rules) == "table" then
				for _, rl in ipairs(parsed.rules) do
					for _, k in ipairs({ "domain", "domain_suffix", "domain_keyword", "domain_regex", "ip_cidr" }) do
						local arr = rl[k]
						if type(arr) == "string" then arr = { arr } end
						if type(arr) == "table" then
							for _, v in ipairs(arr) do
								local sv = tostring(v)
								total_cnt = total_cnt + 1
								type_counts[k] = (type_counts[k] or 0) + 1
								if kw == "" or sv:lower():find(kw, 1, true) then
									matched_cnt = matched_cnt + 1
									if #entries < limit then
										entries[#entries + 1] = k .. ": " .. sv
									end
								end
							end
						end
					end
				end
			end
		else
			-- Low-memory streaming line parser for multi-MB rule-sets (e.g. geosite-cn)
			local cur_key = "domain_suffix"
			local fh = io.open(tmp_json, "r")
			if fh then
				for line in fh:lines() do
					local k_hdr = line:match('"([%w_]+)"%s*:%s*%[')
					if k_hdr and type_counts[k_hdr] ~= nil then
						cur_key = k_hdr
					else
						local val = line:match('^%s*"([^"]+)"%s*,?%s*$')
						if val and cur_key then
							total_cnt = total_cnt + 1
							type_counts[cur_key] = (type_counts[cur_key] or 0) + 1
							if kw == "" or val:lower():find(kw, 1, true) then
								matched_cnt = matched_cnt + 1
								if #entries < limit then
									entries[#entries + 1] = cur_key .. ": " .. val
								end
							end
						end
					end
				end
				fh:close()
			end
			pcall(fs.remove, tmp_json)
		end

		local norm_ident = (cat and name) and (cat .. "/" .. name):lower() or target:lower()
		http_write_json({
			ok = true,
			target = (cat and name) and (cat .. "/" .. name) or target,
			total = total_cnt,
			matched = matched_cnt,
			truncated = (matched_cnt > #entries),
			type_counts = type_counts,
			entries = entries,
			refs = shunt_refs[norm_ident] or {},
		})
		return
	end

	if action == "lookup" then
		local raw_q = api.trim(http.formvalue("value") or "")
		if raw_q == "" then
			http_write_json({ ok = false, message = i18n.translate("Please enter a domain or IP address.") })
			return
		end
		-- Strip URL scheme/path if user pasted https://foo.bar/baz
		if raw_q:find("^%a[%w%+%-%.]*://") then
			raw_q = raw_q:gsub("^%a[%w%+%-%.]*://", ""):gsub("[/%?#].*$", "")
		end
		local is_v4 = api.datatypes.ip4addr(raw_q)
		local is_v6 = (not is_v4) and api.datatypes.ip6addr(raw_q)
		if not is_v4 and not is_v6 and raw_q:find(":%d+$") then
			local stripped = raw_q:gsub(":%d+$", "")
			if api.datatypes.ip4addr(stripped) then
				raw_q = stripped; is_v4 = true
			elseif api.datatypes.hostname(stripped) then
				raw_q = stripped
			end
		end
		local q_dom = (not is_v4 and not is_v6) and raw_q:lower():gsub("^%.+", ""):gsub("%.$", "") or nil
		local q_v4_u32 = is_v4 and ipv4_to_u32(raw_q) or nil
		local q_v6_grps = is_v6 and ipv6_to_words(raw_q) or nil

		if q_dom and not api.datatypes.hostname(q_dom) then
			http_write_json({ ok = false, message = i18n.translate("Not a valid domain name or IP address.") })
			return
		end

		local hits_custom = {}
		local hits_shunt = {}
		local hits_stock = {}
		local hits_srs = {}

		-- 1. Check User Custom & Built-In Baseline Lists
		local function check_ip_token(tok)
			tok = api.trim(tostring(tok or ""))
			if tok == "" or tok:sub(1, 1) == "#" then return nil end
			if is_v4 and not tok:find(":", 1, true) and ipv4_in_cidr(q_v4_u32, tok) then return tok end
			if is_v6 and tok:find(":", 1, true) and ipv6_in_cidr(q_v6_grps, tok) then return tok end
			return nil
		end

		local pin_uci_map = {
			block_host  = { sec = "spl_pin_block",  opt = "domains"  },
			block_ip    = { sec = "spl_pin_block",  opt = "ip_cidrs" },
			direct_host = { sec = "spl_pin_direct", opt = "domains"  },
			direct_ip   = { sec = "spl_pin_direct", opt = "ip_cidrs" },
			proxy_host  = { sec = "spl_pin_proxy",  opt = "domains"  },
			proxy_ip    = { sec = "spl_pin_proxy",  opt = "ip_cidrs" },
		}
		local function read_user_lines(fname)
			local sp = pin_uci_map[fname]
			if not sp then return {} end
			local r = uci:get_all(c_config, sp.sec)
			if not r or r.enabled == "0" then return {} end
			return simple_util.to_array(r[sp.opt])
		end
		local function flatten_builtin_tokens(bkey)
			local out = {}
			for _, entry in ipairs((simple_util.BUILTIN_CUSTOM_RULES and simple_util.BUILTIN_CUSTOM_RULES[bkey]) or {}) do
				if type(entry) == "table" and type(entry.items) == "table" then
					for _, it in ipairs(entry.items) do out[#out + 1] = it end
				elseif type(entry) == "string" then
					out[#out + 1] = entry
				end
			end
			return out
		end
		if q_dom then
			for _, grp in ipairs({
				{ list = read_user_lines("block_host"), label = i18n.translate("Custom Block Domains"), tone = "red" },
				{ list = read_user_lines("direct_host"), label = i18n.translate("User Direct Domains"), tone = "green" },
				{ list = read_user_lines("proxy_host"), label = i18n.translate("User Proxy Domains"), tone = "blue" },
				{ list = flatten_builtin_tokens("direct_host"), label = i18n.translate("Built-in Direct Baseline"), tone = "green" },
				{ list = flatten_builtin_tokens("proxy_host"), label = i18n.translate("Built-in Proxy Baseline"), tone = "blue" },
			}) do
				for _, tok in ipairs(grp.list or {}) do
					local m = domain_matches_rule_token(q_dom, tok)
					if m then
						hits_custom[#hits_custom + 1] = { source = grp.label, matched = m, tone = grp.tone }
						break
					end
				end
			end
		else
			for _, grp in ipairs({
				{ list = read_user_lines("block_ip"), label = i18n.translate("Custom Block IPs"), tone = "red" },
				{ list = read_user_lines("direct_ip"), label = i18n.translate("User Direct IPs"), tone = "green" },
				{ list = read_user_lines("proxy_ip"), label = i18n.translate("User Proxy IPs"), tone = "blue" },
				{ list = flatten_builtin_tokens("direct_ip"), label = i18n.translate("Built-in Direct IP Baseline"), tone = "green" },
				{ list = flatten_builtin_tokens("proxy_ip"), label = i18n.translate("Built-in Proxy IP Baseline"), tone = "blue" },
			}) do
				for _, tok in ipairs(grp.list or {}) do
					local m = check_ip_token(tok)
					if m then
						hits_custom[#hits_custom + 1] = { source = grp.label, matched = m, tone = grp.tone }
						break
					end
				end
			end
		end

		-- 2. Check Simple Shunt inline custom domains / IPs
		uci_foreach("simple_shunt_rule", function(r)
			local rid = r[".name"] or ""
			if rid == "" then return end
			local rmk = r.remarks or rid
			if q_dom then
				for _, line in ipairs(simple_util.to_array(r.domains)) do
					local m = domain_matches_rule_token(q_dom, line)
					if m then
						hits_shunt[#hits_shunt + 1] = { id = rid, remarks = rmk, enabled = (r.enabled ~= "0"), matched = m }
						break
					end
				end
			else
				for _, line in ipairs(simple_util.to_array(r.ip_cidrs)) do
					local m = check_ip_token(line)
					if m then
						hits_shunt[#hits_shunt + 1] = { id = rid, remarks = rmk, enabled = (r.enabled ~= "0"), matched = m }
						break
					end
				end
			end
		end)

		-- 3. Check Stock Rule Files (gfwlist / chnlist / chnroute / chnroute6)
		if q_dom then
			for _, sf in ipairs({
				{ name = "chnlist", label = "chnlist", tone = "green" },
				{ name = "gfwlist", label = "gfwlist", tone = "blue" },
			}) do
				local fh = io.open("/usr/share/kwall/rules/" .. sf.name, "r")
				if fh then
					for line in fh:lines() do
						local m = domain_matches_rule_token(q_dom, line)
						if m then
							hits_stock[#hits_stock + 1] = { source = sf.label, matched = m, tone = sf.tone }
							break
						end
					end
					fh:close()
				end
			end
		else
			local sfile = is_v4 and "chnroute" or "chnroute6"
			local fh = io.open("/usr/share/kwall/rules/" .. sfile, "r")
			if fh then
				for line in fh:lines() do
					local m = check_ip_token(line)
					if m then
						hits_stock[#hits_stock + 1] = { source = sfile, matched = m, tone = "green" }
						break
					end
				end
				fh:close()
			end
		end

		-- 4. Sequential low-memory scan across locally cached .srs files
		local scanned_srs = 0
		if sb_bin then
			local want_cat = q_dom and "geosite" or "geoip"
			local seen_ident = {}
			local candidate_files = {}
			for _, dir_info in ipairs({
				{ dir = "/etc/kwall/rules_cache", sep = "_" },
				{ dir = "/usr/share/sing-box", sep = "-" },
			}) do
				local diter = fs.dir(dir_info.dir)
				if type(diter) == "function" then
					for fn in diter do
						local pfx = want_cat .. dir_info.sep
						if fn:sub(1, #pfx) == pfx and fn:sub(-4) == ".srs" then
							local rname = fn:sub(#pfx + 1, -5)
							local ident = want_cat .. "/" .. rname
							if not seen_ident[ident:lower()] then
								local full_p = dir_info.dir .. "/" .. fn
								local sz = fs.stat(full_p, "size") or 0
								if sz > 0 then
									seen_ident[ident:lower()] = true
									candidate_files[#candidate_files + 1] = { ident = ident, path = full_p }
								end
							end
						end
					end
				end
			end

			local tmp_json = api.TMP_PATH .. "/srs_lkp_" .. tostring(nixio.getpid()) .. ".json"
			for _, cf in ipairs(candidate_files) do
				local rc = luci.sys.call(string.format("%s rule-set decompile %s -o %s >/dev/null 2>&1",
					util.shellquote(sb_bin), util.shellquote(cf.path), util.shellquote(tmp_json)))
				if rc == 0 and fs.access(tmp_json) then
					scanned_srs = scanned_srs + 1
					local matched_expr = nil
					local jsize = fs.stat(tmp_json, "size") or 0
					if jsize > 0 and jsize <= 1800000 then
						local parsed = jsonParse(fs.readfile(tmp_json) or "")
						if parsed and type(parsed.rules) == "table" then
							for _, rl in ipairs(parsed.rules) do
								if q_dom then
									for _, d in ipairs(type(rl.domain) == "table" and rl.domain or (rl.domain and { rl.domain } or {})) do
										if q_dom == tostring(d):lower() then matched_expr = "domain: " .. d; break end
									end
									if not matched_expr then
										for _, ds in ipairs(type(rl.domain_suffix) == "table" and rl.domain_suffix or (rl.domain_suffix and { rl.domain_suffix } or {})) do
											local clean_s = tostring(ds):lower():gsub("^%.+", "")
											if q_dom == clean_s or q_dom:sub(-(#clean_s + 1)) == ("." .. clean_s) then
												matched_expr = "domain_suffix: " .. ds; break
											end
										end
									end
									if not matched_expr then
										for _, dk in ipairs(type(rl.domain_keyword) == "table" and rl.domain_keyword or (rl.domain_keyword and { rl.domain_keyword } or {})) do
											local kw_s = tostring(dk):lower()
											if kw_s ~= "" and q_dom:find(kw_s, 1, true) then
												matched_expr = "domain_keyword: " .. dk; break
											end
										end
									end
								else
									for _, cidr in ipairs(type(rl.ip_cidr) == "table" and rl.ip_cidr or (rl.ip_cidr and { rl.ip_cidr } or {})) do
										if check_ip_token(cidr) then
											matched_expr = "ip_cidr: " .. cidr; break
										end
									end
								end
								if matched_expr then break end
							end
						end
					else
						-- Streaming line scan for oversized .srs (zero DOM allocation)
						local cur_key = "domain_suffix"
						local fh = io.open(tmp_json, "r")
						if fh then
							for line in fh:lines() do
								local k_hdr = line:match('"([%w_]+)"%s*:%s*%[')
								if k_hdr then
									cur_key = k_hdr
								else
									local val = line:match('^%s*"([^"]+)"%s*,?%s*$')
									if val then
										if q_dom then
											local lv = val:lower()
											if cur_key == "domain" and q_dom == lv then
												matched_expr = "domain: " .. val; break
											elseif cur_key == "domain_suffix" then
												local cs = lv:gsub("^%.+", "")
												if q_dom == cs or q_dom:sub(-(#cs + 1)) == ("." .. cs) then
													matched_expr = "domain_suffix: " .. val; break
												end
											elseif cur_key == "domain_keyword" and lv ~= "" and q_dom:find(lv, 1, true) then
												matched_expr = "domain_keyword: " .. val; break
											end
										elseif cur_key == "ip_cidr" and check_ip_token(val) then
											matched_expr = "ip_cidr: " .. val; break
										end
									end
								end
							end
							fh:close()
						end
					end
					pcall(fs.remove, tmp_json)
					if matched_expr then
						hits_srs[#hits_srs + 1] = {
							key = cf.ident,
							matched = matched_expr,
							refs = shunt_refs[cf.ident:lower()] or {},
						}
					end
				else
					pcall(fs.remove, tmp_json)
				end
			end
		end

		http_write_json({
			ok = true,
			query = q_dom or raw_q,
			query_type = q_dom and "domain" or (is_v4 and "ipv4" or "ipv6"),
			scanned_srs = scanned_srs,
			hits_custom = hits_custom,
			hits_shunt = hits_shunt,
			hits_stock = hits_stock,
			hits_srs = hits_srs,
			shunt_rules = shunt_rules_list,
		})
		return
	end

	http_write_json({ ok = false, message = "Unknown action" })
end

M.rule_update_status = rule_update_status
M.srs_inspector = srs_inspector
M.server_update_config = server_update_config
M.save_server_user_quick = save_server_user_quick
M.save_server_quick = save_server_quick
M.server_status = server_status
M.server_log = server_log
M.server_get_log = server_get_log
M.server_clear_log = server_clear_log
M.create_backup = create_backup
M.inspect_backup = inspect_backup
M.restore_backup = restore_backup
M.snapshot_action = snapshot_action
M.save_auto_snapshot = save_auto_snapshot
M.reset_config = reset_config

-- Zero-dependency `curl -K` WebDAV Cloud Backup & Restore (0600 ephemeral config, zero `ps` password exposure)
local function escape_curl_cfg_str(s)
	return tostring(s or ""):gsub("\\", "\\\\"):gsub('"', '\\"'):gsub("\r", ""):gsub("\n", "")
end

local function normalize_webdav_base_and_dir(raw_url, raw_dir)
	local u = api.trim(tostring(raw_url or ""))
	if not u:lower():match("^https?://[^/%s]+") then
		return nil, nil, i18n.translate("WebDAV URL must start with https:// or http://")
	end
	u = u:gsub("/+$", "")
	local d = api.trim(tostring(raw_dir or "")):gsub("^/+", ""):gsub("/+$", ""):gsub("%.%.", "")
	if d == "" then d = "KWall_Backup" end
	if not d:match("^[%w_%-%.%/]+$") then
		return nil, nil, i18n.translate("WebDAV directory name contains unsupported characters.")
	end
	return u, d, nil
end

local function exec_webdav_curl(opts)
	local cfg_file = "/tmp/kwl_wd_cfg_" .. tostring(nixio.getpid() or "0") .. "_" .. api.gen_random_char(6)
	local out_file = opts.out_file or ("/tmp/kwl_wd_out_" .. api.gen_random_char(6))
	local own_out = (opts.out_file == nil)

	local function run_once(proxy_url)
		local lines = {
			'url = "' .. escape_curl_cfg_str(opts.url) .. '"',
			'user = "' .. escape_curl_cfg_str((opts.user or "") .. ":" .. (opts.password or "")) .. '"',
			'connect-timeout = 8',
			'max-time = ' .. tostring(tonumber(opts.max_time) or 30),
			'location',
			'silent',
			'show-error',
		}
		if proxy_url and proxy_url ~= "" then
			lines[#lines + 1] = 'proxy = "' .. escape_curl_cfg_str(proxy_url) .. '"'
		else
			lines[#lines + 1] = 'noproxy = "*"'
		end
		if opts.method and opts.method ~= "" then
			lines[#lines + 1] = 'request = "' .. escape_curl_cfg_str(opts.method) .. '"'
		end
		for _, h in ipairs(opts.headers or {}) do
			lines[#lines + 1] = 'header = "' .. escape_curl_cfg_str(h) .. '"'
		end
		if opts.upload_file then
			lines[#lines + 1] = 'upload-file = "' .. escape_curl_cfg_str(opts.upload_file) .. '"'
		end
		lines[#lines + 1] = 'output = "' .. escape_curl_cfg_str(out_file) .. '"'
		lines[#lines + 1] = 'write-out = "%{http_code}"'

		fs.writefile(cfg_file, table.concat(lines, "\n") .. "\n")
		pcall(fs.chmod, cfg_file, 0600)
		local raw_w = luci.sys.exec("/usr/bin/curl -K " .. util.shellquote(cfg_file) .. " 2>/dev/null; printf ':%s' $?") or ""
		pcall(api.remove, cfg_file)
		local hcode, rc = raw_w:match("^(%d*):(%d+)%s*$")
		return tonumber(rc) or 1, tonumber(hcode) or 0
	end

	-- Dual-path resilience: Direct first, automatic fallback to active local SOCKS5 proxy on transport failure
	local rc, hcode = run_once(nil)
	if (rc ~= 0 or hcode == 0) and api.get_cache_var("ENABLED_DEFAULT_ACL") == "1" then
		local gs = api.trim(tostring(api.get_cache_var("GLOBAL_SOCKS_server") or ""))
		if gs ~= "" then
			rc, hcode = run_once("socks5h://" .. gs)
		end
	end

	local body = ""
	if own_out then
		if fs.access(out_file) then body = fs.readfile(out_file) or "" end
		pcall(api.remove, out_file)
	end
	return rc, hcode, body
end

local function get_saved_webdav_creds(form_override)
	local raw_url = form_override and http.formvalue("webdav_url") or nil
	local raw_usr = form_override and http.formvalue("webdav_user") or nil
	local raw_pwd = form_override and http.formvalue("webdav_password") or nil
	local raw_dir = form_override and http.formvalue("webdav_dir") or nil

	local url = api.trim((raw_url and raw_url ~= "") and raw_url or (uci_get("@global[0]", "webdav_url") or ""))
	local usr = api.trim((raw_usr and raw_usr ~= "") and raw_usr or (uci_get("@global[0]", "webdav_user") or ""))
	local pwd = (raw_pwd and raw_pwd ~= "" and raw_pwd ~= "********") and raw_pwd or (uci_get("@global[0]", "webdav_password") or "")
	local dir = api.trim((raw_dir and raw_dir ~= "") and raw_dir or (uci_get("@global[0]", "webdav_dir") or "KWall_Backup"))
	return url, usr, pwd, dir
end

local function parse_webdav_propfind_xml(xml_body, dir_name)
	local list = {}
	local seen = {}
	for resp in tostring(xml_body or ""):gmatch("<[%w_:]*response[^>]*>(.-)</[%w_:]*response>") do
		local href = resp:match("<[%w_:]*href[^>]*>(.-)</[%w_:]*href>") or ""
		href = api.UrlDecode(api.trim(href))
		local fname = href:match("([^/]+%.tar%.gz)$")
		if fname and fname:match("^[%w_%-%.]+%.tar%.gz$") and not seen[fname] then
			seen[fname] = true
			local sz_str = resp:match("<[%w_:]*getcontentlength[^>]*>(%d+)</[%w_:]*getcontentlength>")
			local lm_str = resp:match("<[%w_:]*getlastmodified[^>]*>(.-)</[%w_:]*getlastmodified>") or ""
			list[#list + 1] = {
				name = fname,
				size = tonumber(sz_str) or 0,
				last_modified = api.trim(lm_str),
			}
		end
	end
	table.sort(list, function(a, b) return a.name > b.name end)
	return list
end

local function webdav_action()
	local act = api.trim(http.formvalue("act") or "get_config")
	if act == "get_config" then
		local u, usr, pwd, d = get_saved_webdav_creds(false)
		http_write_json({
			ok = true,
			webdav_url = u,
			webdav_user = usr,
			has_password = (pwd ~= ""),
			webdav_dir = (d ~= "" and d or "KWall_Backup"),
		})
		return
	end

	local raw_u, usr, pwd, raw_d = get_saved_webdav_creds(true)
	if raw_u == "" or usr == "" or pwd == "" then
		http_write_json({ ok = false, message = i18n.translate("Please fill in WebDAV Server URL, Username, and Password first.") })
		return
	end
	local base_u, dir_d, u_err = normalize_webdav_base_and_dir(raw_u, raw_d)
	if not base_u then
		http_write_json({ ok = false, message = u_err })
		return
	end

	-- Persist credentials when saving or testing
	if act == "save_and_test" or http.formvalue("save_creds") == "1" then
		local cur = require("luci.model.uci").cursor()
		cur:set(c_config, "@global[0]", "webdav_url", base_u)
		cur:set(c_config, "@global[0]", "webdav_user", usr)
		cur:set(c_config, "@global[0]", "webdav_password", pwd)
		cur:set(c_config, "@global[0]", "webdav_dir", dir_d)
		cur:save(c_config)
		cur:commit(c_config)
	end

	local dir_url = base_u .. "/" .. dir_d .. "/"

	-- Ensure remote directory exists (MKCOL returns 201 Created or 405/301/200 if already exists)
	local function ensure_remote_dir()
		local cur_u = base_u
		for seg in dir_d:gmatch("[^/]+") do
			cur_u = cur_u .. "/" .. seg
			exec_webdav_curl({ url = cur_u .. "/", user = usr, password = pwd, method = "MKCOL", max_time = 12 })
		end
	end

	if act == "save_and_test" then
		ensure_remote_dir()
		local probe_f = "/tmp/kwl_wd_probe_" .. api.gen_random_char(5)
		fs.writefile(probe_f, "kwall-webdav-ok\n")
		local probe_u = dir_url .. ".kwall_probe_test"
		local rc, hc = exec_webdav_curl({ url = probe_u, user = usr, password = pwd, upload_file = probe_f, max_time = 15 })
		pcall(api.remove, probe_f)
		if rc ~= 0 or hc < 200 or hc >= 300 then
			http_write_json({
				ok = false,
				message = string.format(i18n.translate("WebDAV connection or write check failed (HTTP %s). Verify URL, App Password, and directory permissions."), tostring(hc > 0 and hc or rc)),
			})
			return
		end
		exec_webdav_curl({ url = probe_u, user = usr, password = pwd, method = "DELETE", max_time = 10 })
		http_write_json({ ok = true, message = i18n.translate("WebDAV read/write check passed and configuration saved.") })
		return
	elseif act == "upload" then
		ensure_remote_dir()
		local existing_files = {}
		for _, bf in ipairs(backup_files) do
			if fs.access(bf) then
				existing_files[#existing_files + 1] = util.shellquote(bf)
			end
		end
		if #existing_files == 0 then
			http_write_json({ ok = false, message = i18n.translate("Failed to create local backup archive for upload.") })
			return
		end
		local tmp_arc = string.format("/tmp/kwl_wd_upload_%d.tar.gz", os.time())
		local version_file = "/tmp/kwall-version"
		local version = (api.get_version() or ""):match("^([^-]+)") or ""
		fs.writefile(version_file, version .. "\n")
		local trc = luci.sys.call("tar -czf " .. util.shellquote(tmp_arc) .. " " .. table.concat(existing_files, " ") .. " -C /tmp kwall-version >/dev/null 2>&1")
		api.remove(version_file)
		if trc ~= 0 or not fs.access(tmp_arc) then
			api.remove(tmp_arc)
			http_write_json({ ok = false, message = i18n.translate("Failed to create local backup archive for upload.") })
			return
		end
		local host_lbl = api.trim(luci.sys.exec("uci -q get system.@system[0].hostname 2>/dev/null") or "OpenWrt"):gsub("[^%w_%-]", "")
		if host_lbl == "" then host_lbl = "OpenWrt" end
		local remote_name = string.format("kwall-%s-%s.tar.gz", host_lbl, os.date("%Y%m%d-%H%M%S"))
		local rc, hc = exec_webdav_curl({
			url = dir_url .. remote_name,
			user = usr,
			password = pwd,
			upload_file = tmp_arc,
			max_time = 45,
		})
		api.remove(tmp_arc)
		if rc ~= 0 or hc < 200 or hc >= 300 then
			http_write_json({
				ok = false,
				message = string.format(i18n.translate("Cloud upload failed (HTTP %s)."), tostring(hc > 0 and hc or rc)),
			})
			return
		end
		local _, lhc, xml_b = exec_webdav_curl({
			url = dir_url,
			user = usr,
			password = pwd,
			method = "PROPFIND",
			headers = { "Depth: 1" },
			max_time = 18,
		})
		local items = (lhc >= 200 and lhc < 300) and parse_webdav_propfind_xml(xml_b, dir_d) or {}
		http_write_json({ ok = true, uploaded = remote_name, list = items })
		return
	elseif act == "list" then
		ensure_remote_dir()
		local rc, hc, xml_b = exec_webdav_curl({
			url = dir_url,
			user = usr,
			password = pwd,
			method = "PROPFIND",
			headers = { "Depth: 1" },
			max_time = 18,
		})
		if rc ~= 0 or hc < 200 or hc >= 300 then
			http_write_json({
				ok = false,
				message = string.format(i18n.translate("Failed to list WebDAV directory (HTTP %s)."), tostring(hc > 0 and hc or rc)),
			})
			return
		end
		http_write_json({ ok = true, list = parse_webdav_propfind_xml(xml_b, dir_d) })
		return
	elseif act == "stage_cloud" then
		local fname = api.trim(http.formvalue("name") or "")
		if not fname:match("^[%w_%-%.]+%.tar%.gz$") or fname:find("%.%.") then
			http_write_json({ ok = false, message = i18n.translate("Invalid cloud backup filename.") })
			return
		end
		local token = "kwl_stage_" .. api.gen_random_char(10)
		local stage_p = "/tmp/" .. token
		local rc, hc = exec_webdav_curl({
			url = dir_url .. fname,
			user = usr,
			password = pwd,
			out_file = stage_p,
			max_time = 45,
		})
		if rc ~= 0 or hc < 200 or hc >= 300 or not fs.access(stage_p) then
			pcall(api.remove, stage_p)
			http_write_json({ ok = false, message = i18n.translate("Failed to download cloud backup archive.") })
			return
		end
		local ok_tar, tar_err = api.verify_tar_gz_safe(stage_p)
		if not ok_tar then
			pcall(api.remove, stage_p)
			http_write_json({ ok = false, message = tar_err })
			return
		end
		local temp_dir = "/tmp/kwl_wds_ins_" .. api.gen_random_char(5)
		fs.mkdirr(temp_dir)
		if luci.sys.call("tar -xzf " .. util.shellquote(stage_p) .. " -C " .. util.shellquote(temp_dir) .. " >/dev/null 2>&1") ~= 0 then
			pcall(api.remove, temp_dir)
			pcall(api.remove, stage_p)
			http_write_json({ ok = false, message = i18n.translate("Downloaded cloud archive is corrupt or not a valid tar.gz backup.") })
			return
		end
		local summary = inspect_extracted_dir(temp_dir)
		pcall(api.remove, temp_dir)
		http_write_json({ ok = true, status = "ready", stage_token = token, summary = summary, cloud_name = fname })
		return
	elseif act == "delete_cloud" then
		local fname = api.trim(http.formvalue("name") or "")
		if not fname:match("^[%w_%-%.]+%.tar%.gz$") or fname:find("%.%.") then
			http_write_json({ ok = false, message = i18n.translate("Invalid cloud backup filename.") })
			return
		end
		local rc, hc = exec_webdav_curl({
			url = dir_url .. fname,
			user = usr,
			password = pwd,
			method = "DELETE",
			max_time = 15,
		})
		if rc ~= 0 or (hc ~= 200 and hc ~= 204 and hc ~= 404) then
			http_write_json({ ok = false, message = string.format(i18n.translate("Failed to delete cloud backup (HTTP %s)."), tostring(hc)) })
			return
		end
		http_write_json({ ok = true })
		return
	end
	http_write_json({ ok = false, message = "Unknown WebDAV action" })
end

local function external_rulesets_action()
	local simple_util = require "luci.kwall.util_simple_shunt"
	local act = api.trim(http.formvalue("act") or "list")
	local cache_dir = "/etc/kwall/rules_cache"
	local mf_path = cache_dir .. "/manifest.json"

	local function load_manifest()
		if fs.access(mf_path) then
			local ok_m, tbl = pcall(jsonParse, fs.readfile(mf_path) or "")
			if ok_m and type(tbl) == "table" then return tbl end
		end
		return {}
	end

	local url_refs = {}
	local ordered_urls = {}
	uci_foreach("simple_shunt_rule", function(r)
		local rid = r[".name"] or ""
		if rid == "" or rid:find("^spl_dev_") then return end
		local rmk = r.remarks or rid
		local en = (r.enabled ~= "0")
		for _, u in ipairs(simple_util.to_array(r.rule_set_urls)) do
			local cu = api.trim(u)
			if cu ~= "" then
				if not url_refs[cu] then
					url_refs[cu] = {}
					ordered_urls[#ordered_urls + 1] = cu
				end
				url_refs[cu][#url_refs[cu] + 1] = { id = rid, remarks = rmk, enabled = en }
			end
		end
	end)

	if act == "refresh_one" then
		local target_u = api.trim(http.formvalue("url") or "")
		if target_u == "" or not target_u:lower():match("^https?://") then
			http_write_json({ ok = false, message = i18n.translate("Invalid external rule-set URL.") })
			return
		end
		local path, cat, fmt = simple_util.ensure_clash_ruleset_cached(target_u, target_u, false, true)
		local ok_v, v_detail = false, "missing"
		if path and simple_util.validate_ruleset_file_integrity then
			ok_v, v_detail = simple_util.validate_ruleset_file_integrity(path, fmt)
		end
		http_write_json({
			ok = (path ~= nil and ok_v),
			url = target_u,
			path = path,
			format = fmt,
			category = cat,
			integrity = v_detail,
		})
		return
	end

	local mf = load_manifest()
	local active_stems = {}
	local items = {}
	for _, cu in ipairs(ordered_urls) do
		local dg = (api.md5_string and api.md5_string(cu)) or cu:gsub("[^%w]", "_"):sub(-24)
		local stem_name = "clash_rs_" .. dg:sub(1, 16)
		active_stems[stem_name] = true
		local srs_p = cache_dir .. "/" .. stem_name .. ".srs"
		local js_p = cache_dir .. "/" .. stem_name .. ".json"
		local chosen_p = fs.access(srs_p) and srs_p or (fs.access(js_p) and js_p or nil)
		local fmt = (chosen_p == srs_p) and "binary" or ((chosen_p == js_p) and "source" or "none")
		local sz = chosen_p and (tonumber(fs.stat(chosen_p, "size") or 0) or 0) or 0
		local mt = chosen_p and (tonumber(fs.stat(chosen_p, "mtime") or 0) or 0) or 0
		local m_entry = type(mf[cu]) == "table" and mf[cu] or nil
		if m_entry and tonumber(m_entry.updated) and tonumber(m_entry.updated) > 0 then
			mt = tonumber(m_entry.updated)
		end
		local ok_v, v_detail = false, "not_cached"
		if chosen_p and simple_util.validate_ruleset_file_integrity then
			ok_v, v_detail = simple_util.validate_ruleset_file_integrity(chosen_p, fmt)
		end
		items[#items + 1] = {
			url = cu,
			cached = (chosen_p ~= nil and sz > 0),
			valid = ok_v,
			integrity = v_detail,
			format = fmt,
			size = sz,
			updated = mt,
			updated_str = (mt >= 946684800) and os.date("%Y-%m-%d %H:%M", mt) or "",
			rules = url_refs[cu] or {},
		}
	end

	-- Count orphan custom ruleset files in /etc/kwall/rules_cache
	local orphan_cnt = 0
	local orphan_bytes = 0
	local iter = fs.dir(cache_dir)
	if type(iter) == "function" then
		for fn in iter do
			local cstem = fn:match("^(clash_rs_[0-9a-fA-F_]+)%.srs$") or fn:match("^(clash_rs_[0-9a-fA-F_]+)%.json$")
			if cstem and not active_stems[cstem] then
				orphan_cnt = orphan_cnt + 1
				orphan_bytes = orphan_bytes + (tonumber(fs.stat(cache_dir .. "/" .. fn, "size") or 0) or 0)
			end
		end
	end

	http_write_json({
		ok = true,
		items = items,
		orphan_count = orphan_cnt,
		orphan_bytes = orphan_bytes,
	})
end

local function pkg_update_action()
	local act = api.trim(http.formvalue("act") or "status")
	local app = api.trim(http.formvalue("app") or "all")
	if act == "check" then
		local skip_ref = (http.formvalue("skip_refresh") == "1")
		local res = api.to_pkg_check_batch(app, skip_ref)
		http_write_json(res)
		return
	elseif act == "upgrade" then
		local force = (http.formvalue("force") == "1")
		local res = api.start_bg_pkg_batch_update(app, force)
		http_write_json(res)
		return
	elseif act == "status" then
		local res = api.get_bg_pkg_batch_status()
		http_write_json(res)
		return
	end
	http_write_json({ code = 1, error = "Unknown package action" })
end

M.pkg_update_action = pkg_update_action
M.external_rulesets_action = external_rulesets_action
M.webdav_action = webdav_action
M.flush_set = flush_set

return M
