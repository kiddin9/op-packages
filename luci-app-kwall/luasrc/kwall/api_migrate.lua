-- Copyright (C) 2026 kiddin9
-- Lazy-loaded KWall API extension module (transparently mounted into luci.kwall.api)
local _M = require "luci.kwall.api"
local com = _M._com
local is_placeholder_node_addr = _M._is_placeholder_node_addr
setfenv(1, _M)
local _MIGRATE_STAMP_FILE = '/var/run/kwall_schema_migrated.stamp'
local function _get_cfg_mtime_sig(cfg, srv_cfg)
	local m1 = fs.stat('/etc/config/' .. tostring(cfg), 'mtime') or 0
	local m2 = fs.stat('/etc/config/' .. tostring(srv_cfg), 'mtime') or 0
	return tostring(m1) .. ':' .. tostring(m2)
end
local function _migrate_legacy_configs_impl(custom_uci, custom_cfg_name, custom_srv_cfg_name)
	local cur = custom_uci or require("luci.model.uci").cursor()
	local cfg = custom_cfg_name or appname
	local srv_cfg = custom_srv_cfg_name or (appname .. "_server")
	local client_changed = false
	local server_changed = false
	local mig_nodes = 0
	local mig_socks = 0
	local mig_srv = 0

	-- 1. Client nodes: Hysteria2 / Naiveproxy -> native Sing-Box
	local valid_normal_nodes = {}
	cur:foreach(cfg, "nodes", function(s)
		local sid = s[".name"]
		if not sid then return end
		if s.type == "Hysteria2" then
			cur:set(cfg, sid, "type", "sing-box")
			cur:set(cfg, sid, "protocol", "hysteria2")
			cur:set(cfg, sid, "tls", "1")
			if s.fast_open == "1" then
				cur:set(cfg, sid, "tcp_fast_open", "1")
			end
			cur:delete(cfg, sid, "fast_open")
			client_changed = true
			mig_nodes = mig_nodes + 1
			valid_normal_nodes[sid] = true
		elseif s.type == "Naiveproxy" then
			cur:set(cfg, sid, "type", "sing-box")
			if s.protocol == "quic" then
				cur:set(cfg, sid, "naive_quic", "1")
			end
			cur:set(cfg, sid, "protocol", "naive")
			cur:set(cfg, sid, "tls", "1")
			client_changed = true
			mig_nodes = mig_nodes + 1
			valid_normal_nodes[sid] = true
		elseif s.type == "Socks" then
			cur:set(cfg, sid, "type", "sing-box")
			cur:set(cfg, sid, "protocol", "socks")
			for _, fk in ipairs({ "address", "port", "username", "password" }) do
				if (not s[fk] or s[fk] == "") and s["socks_" .. fk] and s["socks_" .. fk] ~= "" then
					cur:set(cfg, sid, fk, s["socks_" .. fk])
				end
				cur:delete(cfg, sid, "socks_" .. fk)
			end
			client_changed = true
			mig_nodes = mig_nodes + 1
			valid_normal_nodes[sid] = true
		else
			local proto = tostring(s.protocol or "")
			if proto:sub(1, 1) ~= "_" then
				valid_normal_nodes[sid] = true
			end
		end
		if s.mux_type == "rmux" then
			cur:set(cfg, sid, "mux_type", "h2mux")
			client_changed = true
		end
		if s.shadowtls == "1" and s.shadowtls_version ~= "3" then
			cur:set(cfg, sid, "shadowtls_version", "3")
			client_changed = true
		end
		if s.hysteria2_obfs_type == "gecko" then
			cur:delete(cfg, sid, "hysteria2_obfs_type")
			cur:delete(cfg, sid, "hysteria2_obfs_password")
			client_changed = true
		end
		if s.override_address ~= nil or s.override_port ~= nil then
			local ov_addr = trim(tostring(s.override_address or "")):gsub("^%[", ""):gsub("%]$", "")
			local ov_port = tonumber(s.override_port)
			local proto = tostring(s.protocol or "")
			local is_sub = (tostring(s.add_mode or "0") == "2")
			local locked = is_sub and parse_user_edited_set(s.user_edited) or nil
			local orig = (is_sub and s.sub_orig and jsonc.parse(s.sub_orig)) or nil
			if is_sub and type(orig) ~= "table" then orig = {} end
			local function lock_mig_field(fk, old_v)
				if not is_sub then return end
				if orig[fk] == nil then
					orig[fk] = (old_v ~= nil and old_v ~= "") and old_v or "__nil__"
				end
				locked[fk] = true
			end
			if ov_addr ~= "" and proto:sub(1, 1) ~= "_" then
				local orig_host = trim(tostring(s.address or ""))
				if orig_host ~= "" and not is_ip(orig_host) then
					if (s.tls == "1" or s.reality == "1") and trim(tostring(s.tls_serverName or "")) == "" then
						cur:set(cfg, sid, "tls_serverName", orig_host)
						lock_mig_field("tls_serverName", "")
					end
					if s.transport == "ws" and trim(tostring(s.ws_host or "")) == "" then
						cur:set(cfg, sid, "ws_host", orig_host)
						lock_mig_field("ws_host", "")
					elseif s.transport == "httpupgrade" and trim(tostring(s.httpupgrade_host or "")) == "" then
						cur:set(cfg, sid, "httpupgrade_host", orig_host)
						lock_mig_field("httpupgrade_host", "")
					elseif s.transport == "http" and ((type(s.http_host) == "table" and #s.http_host == 0) or (type(s.http_host) ~= "table" and trim(tostring(s.http_host or "")) == "")) then
						cur:set_list(cfg, sid, "http_host", { orig_host })
						lock_mig_field("http_host", "")
					elseif s.transport == "xhttp" and trim(tostring(s.xhttp_host or "")) == "" then
						cur:set(cfg, sid, "xhttp_host", orig_host)
						lock_mig_field("xhttp_host", "")
					end
				end
				if ov_addr ~= orig_host then
					cur:set(cfg, sid, "address", ov_addr)
					lock_mig_field("address", orig_host)
				end
				if ov_port and ov_port >= 1 and ov_port <= 65535 and tostring(ov_port) ~= tostring(s.port or "") then
					local old_p = tostring(s.port or "")
					cur:set(cfg, sid, "port", tostring(ov_port))
					lock_mig_field("port", old_p)
				end
			end
			if is_sub and locked then
				locked["override_address"] = nil
				locked["override_port"] = nil
				orig["override_address"] = nil
				orig["override_port"] = nil
				local lstr = format_user_edited_str(locked)
				if lstr ~= "" then
					cur:set(cfg, sid, "user_edited", lstr)
					cur:set(cfg, sid, "sub_orig", jsonc.stringify(orig))
				else
					cur:delete(cfg, sid, "user_edited")
					cur:delete(cfg, sid, "sub_orig")
				end
			end
			cur:delete(cfg, sid, "override_address")
			cur:delete(cfg, sid, "override_port")
			client_changed = true
			mig_nodes = mig_nodes + 1
		end
		if s.override_address ~= nil or s.override_port ~= nil then
			local ov_addr = trim(tostring(s.override_address or "")):gsub("^%[", ""):gsub("%]$", "")
			local ov_port = tonumber(s.override_port)
			local proto = tostring(s.protocol or "")
			local is_sub = (tostring(s.add_mode or "0") == "2")
			local locked = is_sub and parse_user_edited_set(s.user_edited) or nil
			local orig = (is_sub and s.sub_orig and jsonc.parse(s.sub_orig)) or nil
			if is_sub and type(orig) ~= "table" then orig = {} end
			local function lock_mig_field(fk, old_v)
				if not is_sub then return end
				if orig[fk] == nil then
					orig[fk] = (old_v ~= nil and old_v ~= "") and old_v or "__nil__"
				end
				locked[fk] = true
			end
			if ov_addr ~= "" and proto:sub(1, 1) ~= "_" then
				local orig_host = trim(tostring(s.address or ""))
				if orig_host ~= "" and not is_ip(orig_host) then
					if (s.tls == "1" or s.reality == "1") and trim(tostring(s.tls_serverName or "")) == "" then
						cur:set(cfg, sid, "tls_serverName", orig_host)
						lock_mig_field("tls_serverName", "")
					end
					if s.transport == "ws" and trim(tostring(s.ws_host or "")) == "" then
						cur:set(cfg, sid, "ws_host", orig_host)
						lock_mig_field("ws_host", "")
					elseif s.transport == "httpupgrade" and trim(tostring(s.httpupgrade_host or "")) == "" then
						cur:set(cfg, sid, "httpupgrade_host", orig_host)
						lock_mig_field("httpupgrade_host", "")
					elseif s.transport == "http" and ((type(s.http_host) == "table" and #s.http_host == 0) or (type(s.http_host) ~= "table" and trim(tostring(s.http_host or "")) == "")) then
						cur:set_list(cfg, sid, "http_host", { orig_host })
						lock_mig_field("http_host", "")
					elseif s.transport == "xhttp" and trim(tostring(s.xhttp_host or "")) == "" then
						cur:set(cfg, sid, "xhttp_host", orig_host)
						lock_mig_field("xhttp_host", "")
					end
				end
				if ov_addr ~= orig_host then
					cur:set(cfg, sid, "address", ov_addr)
					lock_mig_field("address", orig_host)
				end
				if ov_port and ov_port >= 1 and ov_port <= 65535 and tostring(ov_port) ~= tostring(s.port or "") then
					local old_p = tostring(s.port or "")
					cur:set(cfg, sid, "port", tostring(ov_port))
					lock_mig_field("port", old_p)
				end
			end
			if is_sub and locked then
				locked["override_address"] = nil
				locked["override_port"] = nil
				orig["override_address"] = nil
				orig["override_port"] = nil
				local lstr = format_user_edited_str(locked)
				if lstr ~= "" then
					cur:set(cfg, sid, "user_edited", lstr)
					cur:set(cfg, sid, "sub_orig", jsonc.stringify(orig))
				else
					cur:delete(cfg, sid, "user_edited")
					cur:delete(cfg, sid, "sub_orig")
				end
			end
			cur:delete(cfg, sid, "override_address")
			cur:delete(cfg, sid, "override_port")
			client_changed = true
			mig_nodes = mig_nodes + 1
		end
		for _, obs_k in ipairs({
			"alter_id", "global_padding", "authenticated_length",
			"plugin_enabled", "plugin", "plugin_opts",
			"tcp_guise", "tcp_guise_http_host", "tcp_guise_http_path",
			"mkcp_guise", "mkcp_mtu", "mkcp_seed", "mkcp_tti",
			"mkcp_uplinkCapacity", "mkcp_downlinkCapacity", "mkcp_congestion",
			"mkcp_readBufferSize", "mkcp_writeBufferSize",
			"quic_security", "quic_key", "quic_guise",
			"hysteria2_realms", "hysteria2_realm_url", "hysteria2_realm_stun", "hysteria2_realm_upnp",
			"hysteria2_obfs_MinPacketSize", "hysteria2_obfs_MaxPacketSize",
		}) do
			if s[obs_k] ~= nil then
				cur:delete(cfg, sid, obs_k)
				client_changed = true
			end
		end
	end)

	-- 2. Global subscribe legacy core preference cleanup
	cur:foreach(cfg, "global_subscribe", function(gs)
		local sid = gs[".name"]
		for _, k in ipairs({ "default_core_type", "hysteria2_type", "ss_type", "trojan_type", "vmess_type", "vless_type", "other_type" }) do
			local v = cur:get(cfg, sid, k)
			if v ~= nil then
				cur:delete(cfg, sid, k)
				client_changed = true
			end
		end
	end)

	-- 3. Global app -> migrate optional gh_mirror to global_other & prune empty legacy global_app sections
	local migrated_gh_mirror = nil
	local del_gapp_sids = {}
	cur:foreach(cfg, "global_app", function(ga)
		local sid = ga[".name"]
		if not sid then return end
		local ghm = trim(tostring(ga.gh_mirror or ""))
		if ghm ~= "" then
			migrated_gh_mirror = ghm
		end
		del_gapp_sids[#del_gapp_sids + 1] = sid
	end)
	if migrated_gh_mirror then
		cur:foreach(cfg, "global_other", function(go)
			local gsid = go[".name"]
			if gsid and trim(tostring(go.gh_mirror or "")) == "" then
				cur:set(cfg, gsid, "gh_mirror", migrated_gh_mirror)
				client_changed = true
			end
			return false
		end)
	end
	for _, sid in ipairs(del_gapp_sids) do
		cur:delete(cfg, sid)
		client_changed = true
	end

	-- 3a. Global legacy chinadns_ng_default_tag 'smart' -> canonical 'none' & retired custom_list toggle cleanup
	cur:foreach(cfg, "global", function(gl)
		local sid = gl[".name"]
		if not sid then return end
		if gl.chinadns_ng_default_tag == "smart" then
			cur:set(cfg, sid, "chinadns_ng_default_tag", "none")
			client_changed = true
		end
		for _, lk in ipairs({ "use_direct_list", "use_proxy_list", "use_block_list" }) do
			if gl[lk] == "0" then
				cur:delete(cfg, sid, lk)
				client_changed = true
			end
		end
		if cur:get(cfg, sid, "hide_from_luci") ~= nil then
			cur:delete(cfg, sid, "hide_from_luci")
			client_changed = true
		end
		if cur:get(cfg, sid, "flush_set_on_reboot") ~= nil then
			cur:delete(cfg, sid, "flush_set_on_reboot")
			client_changed = true
		end
		if cur:get(cfg, sid, "force_https_soa") ~= nil then
			cur:delete(cfg, sid, "force_https_soa")
			client_changed = true
		end
		if tostring(gl.remote_rewrite_ttl or "") == "30" then
			cur:delete(cfg, sid, "remote_rewrite_ttl")
			client_changed = true
		end
		if cur:get(cfg, sid, "dns_mode_auto") ~= nil then
			cur:delete(cfg, sid, "dns_mode_auto")
			client_changed = true
		end
		if finded_com("sing-box") and (gl.dns_mode == "tcp" or gl.dns_mode == "udp") then
			cur:set(cfg, sid, "dns_mode", "sing-box")
			if trim(tostring(gl.v2ray_dns_mode or "")) == "" then
				cur:set(cfg, sid, "v2ray_dns_mode", "doh")
			end
			client_changed = true
		end
	end)

	-- 3b. Global forwarding legacy default COMMON_TCP_PORTS (split mail ports 465,587,993,995 out of Common Use)
	cur:foreach(cfg, "global_forwarding", function(gf)
		local sid = gf[".name"]
		if sid and gf.tcp_redir_ports == "22,25,53,80,143,443,465,587,853,873,993,995,5222,8080,8443,9418" then
			cur:set(cfg, sid, "tcp_redir_ports", "22,25,53,80,143,443,853,873,5222,8080,8443,9418")
			client_changed = true
		end
	end)

	-- 3c. r75/r77 procd, scheduled auto-restart & 2-tier FakeDNS convergence cleanup
	local del_gdelay_sids = {}
	cur:foreach(cfg, "global_delay", function(gd)
		local sid = gd[".name"]
		if not sid then return end
		for _, dk in ipairs({ "start_daemon", "start_service", "restart_week_mode", "restart_time_mode", "restart_interval_mode" }) do
			if cur:get(cfg, sid, dk) ~= nil then
				cur:delete(cfg, sid, dk)
				client_changed = true
			end
		end
		local sd = trim(tostring(gd.start_delay or ""))
		if sd == "" or sd == "0" or sd == "1" then
			del_gdelay_sids[#del_gdelay_sids + 1] = sid
		end
	end)
	for _, sid in ipairs(del_gdelay_sids) do
		cur:delete(cfg, sid)
		client_changed = true
	end
	cur:foreach(cfg, "global_rules", function(gr)
		local sid = gr[".name"]
		if not sid then return end
		for _, rk in ipairs({ "geosite_update", "v2ray_location_asset" }) do
			if cur:get(cfg, sid, rk) ~= nil then
				cur:delete(cfg, sid, rk)
				client_changed = true
			end
		end
	end)
	local shunt_had_fakedns = false
	cur:foreach(cfg, "nodes", function(nd)
		local sid = nd[".name"]
		if sid and cur:get(cfg, sid, "default_fakedns") ~= nil then
			cur:delete(cfg, sid, "default_fakedns")
			client_changed = true
		end
		if nd.protocol == "_shunt" then
			if cur:get(cfg, sid, "simple_takeover") ~= nil then
				cur:delete(cfg, sid, "simple_takeover")
				client_changed = true
			end
			if nd.fakedns == "1" then
				shunt_had_fakedns = true
			end
		end
	end)
	if shunt_had_fakedns then
		cur:foreach(cfg, "global", function(gl)
			local gsid = gl[".name"]
			if gsid and cur:get(cfg, gsid, "remote_fakedns") == nil then
				cur:set(cfg, gsid, "remote_fakedns", "1")
				client_changed = true
			end
		end)
	end
	cur:foreach(cfg, "simple_shunt_rule", function(sr)
		local sid = sr[".name"]
		if sid and cur:get(cfg, sid, "fakedns") ~= nil then
			cur:delete(cfg, sid, "fakedns")
			client_changed = true
		end
	end)

	-- 4. Per-Socks legacy enable_autoswitch -> native Sing-Box _urltest fallback group
	local socks_obsolete_keys = {
		"enable_autoswitch", "autoswitch_backup_node", "backup_node_add_mode",
		"backup_node_group", "backup_node_match_rule", "autoswitch_restore_switch",
		"autoswitch_testing_time", "autoswitch_connect_timeout", "autoswitch_retry_num",
		"autoswitch_exclude_info", "autoswitch_exclude_mult",
	}
	local pending_ut_groups = {}
	cur:foreach(cfg, "socks", function(sk)
		local sid = sk[".name"]
		if not sid then return end
		if tostring(sk.enable_autoswitch or "0") == "1" then
			local cands = {}
			local seen = {}
			local function add_cand(nid)
				nid = trim(tostring(nid or ""))
				if nid ~= "" and nid ~= "default" and nid ~= "nil" and valid_normal_nodes[nid] and not seen[nid] then
					seen[nid] = true
					cands[#cands + 1] = nid
				end
			end
			add_cand(sk.node)
			local bks = sk.autoswitch_backup_node
			if type(bks) == "table" then
				for _, b in ipairs(bks) do add_cand(b) end
			elseif type(bks) == "string" then
				for b in bks:gmatch("%S+") do add_cand(b) end
			end
			if #cands >= 2 then
				local raw_int = trim(tostring(sk.autoswitch_testing_time or "30"))
				if raw_int == "" then raw_int = "30s"
				elseif raw_int:match("^%d+$") then raw_int = raw_int .. "s" end
				pending_ut_groups[#pending_ut_groups + 1] = {
					socks_id = sid,
					ut_id = "ut_socks_" .. sid:gsub("[^%w_]", "_"),
					port = tostring(sk.port or sid),
					cands = cands,
					interval = raw_int,
				}
			elseif #cands == 1 then
				cur:set(cfg, sid, "node", cands[1])
			end
			mig_socks = mig_socks + 1
		end
		for _, k in ipairs(socks_obsolete_keys) do
			if sk[k] ~= nil then
				cur:delete(cfg, sid, k)
				client_changed = true
			end
		end
	end)

	for _, g in ipairs(pending_ut_groups) do
		cur:section(cfg, "nodes", g.ut_id, {
			type = "sing-box",
			protocol = "_urltest",
			remarks = "Socks " .. g.port .. " Auto",
			urltest_group_type = "fallback",
			urltest_node = g.cands,
			urltest_interval = g.interval,
		})
		cur:set(cfg, g.socks_id, "node", g.ut_id)
		client_changed = true
	end

	-- 4b. Heal orphan subscription nodes stranded under URL-host / placeholder group after profile-title auto-rename
	local sub_remarks_map = {}
	local placeholder_to_real_rmk = {}
	local sub_cnt = 0
	cur:foreach(cfg, "subscribe_list", function(sc)
		local s_rmk = trim(tostring(sc.remark or ""))
		if s_rmk ~= "" then
			sub_cnt = sub_cnt + 1
			sub_remarks_map[s_rmk:lower()] = s_rmk
			local uhost = tostring(sc.url or ""):match("^https?://([^/%?:]+)") or ""
			if uhost ~= "" and uhost:lower() ~= s_rmk:lower() then
				placeholder_to_real_rmk[uhost:lower()] = s_rmk
			end
		end
	end)
	if sub_cnt > 0 then
		if sub_cnt == 1 then
			local only_rmk = next(sub_remarks_map) and sub_remarks_map[next(sub_remarks_map)] or nil
			if only_rmk then
				placeholder_to_real_rmk["remote profile"] = placeholder_to_real_rmk["remote profile"] or only_rmk
				placeholder_to_real_rmk["订阅1"] = placeholder_to_real_rmk["订阅1"] or only_rmk
			end
		end
		-- Remove any placeholder keys that actually belong to a live subscription remark
		for ph_k, _ in pairs(placeholder_to_real_rmk) do
			if sub_remarks_map[ph_k] then
				placeholder_to_real_rmk[ph_k] = nil
			end
		end
		if next(placeholder_to_real_rmk) then
			local real_grp_by_rmk = {}
			local real_grp_count = {}
			local orphan_nodes = {}
			cur:foreach(cfg, "nodes", function(nd)
				local nid = nd[".name"]
				local grp = trim(tostring(nd.group or ""))
				local gl = grp:lower()
				if nid and tostring(nd.add_mode or "") == "2" and grp ~= "" then
					if sub_remarks_map[gl] then
						real_grp_count[gl] = (real_grp_count[gl] or 0) + 1
						if nd.remarks and nd.remarks ~= "" then
							real_grp_by_rmk[gl .. "\0" .. tostring(nd.remarks)] = nid
						end
					elseif placeholder_to_real_rmk[gl] then
						orphan_nodes[#orphan_nodes + 1] = { id = nid, sec = nd, real_rmk = placeholder_to_real_rmk[gl] }
					end
				end
			end)
			if #orphan_nodes > 0 then
				local remap_id = {}
				for _, item in ipairs(orphan_nodes) do
					local target_rmk = item.real_rmk
					local t_gl = target_rmk:lower()
					if (real_grp_count[t_gl] or 0) == 0 then
						-- Target subscription has 0 nodes (Screenshot 1 state): re-attach orphan node in place!
						cur:set(cfg, item.id, "group", target_rmk)
						client_changed = true
					else
						-- Target subscription already has nodes (Screenshot 2 state): carry over fav/locks, remap refs & delete ghost duplicate
						local twin_id = item.sec.remarks and real_grp_by_rmk[t_gl .. "\0" .. tostring(item.sec.remarks)] or nil
						if twin_id then
							remap_id[item.id] = twin_id
							if item.sec.is_fav == "1" then cur:set(cfg, twin_id, "is_fav", "1") end
						end
						if not (item.sec.user_edited and item.sec.user_edited ~= "" and not twin_id) then
							cur:delete(cfg, item.id)
							client_changed = true
						else
							cur:set(cfg, item.id, "group", target_rmk)
							client_changed = true
						end
					end
				end
				if next(remap_id) then
					cur:foreach(cfg, "global", function(g)
						local gid = g[".name"]
						if gid then
							if g.node and remap_id[g.node] then cur:set(cfg, gid, "node", remap_id[g.node]) end
							if g.udp_node and remap_id[g.udp_node] then cur:set(cfg, gid, "udp_node", remap_id[g.udp_node]) end
						end
					end)
					cur:foreach(cfg, "simple_shunt_rule", function(sr)
						if sr[".name"] and sr.node and remap_id[sr.node] then
							cur:set(cfg, sr[".name"], "node", remap_id[sr.node])
						end
					end)
				end
			end
		end
	end

	if client_changed then
		cur:save(cfg)
		cur:commit(cfg)
	end

	-- 5. Server-side users: Hysteria2 -> Sing-Box hysteria2 inbound
	local ok_srv = pcall(function()
		cur:foreach(srv_cfg, "user", function(u)
			local uid = u[".name"]
			if uid and u.type == "Hysteria2" then
				cur:set(srv_cfg, uid, "type", "sing-box")
				cur:set(srv_cfg, uid, "protocol", "hysteria2")
				cur:set(srv_cfg, uid, "tls", "1")
				server_changed = true
				mig_srv = mig_srv + 1
			end
		end)
		cur:foreach(srv_cfg, "global", function(sg)
			local sid = sg[".name"]
			if sid and (tostring(sg.start_delay or "") == "90" or tostring(sg.start_delay or "") == "0") then
				cur:delete(srv_cfg, sid, "start_delay")
				server_changed = true
			end
		end)
	end)
	if ok_srv and server_changed then
		cur:save(srv_cfg)
		cur:commit(srv_cfg)
	end

	return {
		client_changed = client_changed,
		server_changed = server_changed,
		migrated_nodes = mig_nodes,
		migrated_socks = mig_socks,
		migrated_server = mig_srv,
	}
end


function migrate_legacy_configs(custom_uci, custom_cfg_name, custom_srv_cfg_name)
	if not custom_uci then
		local cfg = custom_cfg_name or appname
		local srv_cfg = custom_srv_cfg_name or 'kwall_server'
		local sig = _get_cfg_mtime_sig(cfg, srv_cfg)
		if sig ~= '0:0' and fs.access(_MIGRATE_STAMP_FILE) then
			local saved = trim(fs.readfile(_MIGRATE_STAMP_FILE) or '')
			if saved == sig then
				return { changed = false, server_changed = false, count = 0, cached = true }
			end
		end
		local res = _migrate_legacy_configs_impl(nil, custom_cfg_name, custom_srv_cfg_name)
		local post_sig = _get_cfg_mtime_sig(cfg, srv_cfg)
		if post_sig ~= '0:0' then pcall(fs.writefile, _MIGRATE_STAMP_FILE, post_sig) end
		return res
	end
	return _migrate_legacy_configs_impl(custom_uci, custom_cfg_name, custom_srv_cfg_name)
end
