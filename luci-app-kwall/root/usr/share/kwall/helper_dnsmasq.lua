local api = require "luci.kwall.api"
local sys = api.sys
local fs = api.fs
local TMP = {}

local function tinsert(table_name, val)
	if table_name and type(table_name) == "table" then
		if not TMP[table_name] then
			TMP[table_name] = {}
		end
		if TMP[table_name][val] then
			return false
		end
		table.insert(table_name, val)
		TMP[table_name][val] = true
		return true
	end
	return false
end

local function backup_servers()
	local merged = {}
	local prev_bak = api.uci_get(api.c_config, "@global[0]", "dnsmasq_servers")
	if type(prev_bak) == "table" then
		for _, v in ipairs(prev_bak) do tinsert(merged, v) end
	elseif type(prev_bak) == "string" and prev_bak ~= "" then
		tinsert(merged, prev_bak)
	end
	local DNSMASQ_DNS = api.uci_get("dhcp", "@dnsmasq[0]", "server")
	if type(DNSMASQ_DNS) == "table" then
		for _, v in ipairs(DNSMASQ_DNS) do tinsert(merged, v) end
	elseif type(DNSMASQ_DNS) == "string" and DNSMASQ_DNS ~= "" then
		tinsert(merged, DNSMASQ_DNS)
	end
	if #merged > 0 then
		api.uci_set_c("@global[0]", "dnsmasq_servers", merged)
		api.uci_save_c(true)
	end
end

local function restore_servers()
	local dns_table = {}
	local DNSMASQ_DNS = api.uci_get("dhcp", "@dnsmasq[0]", "server")
	if DNSMASQ_DNS and #DNSMASQ_DNS > 0 then
		for k, v in ipairs(DNSMASQ_DNS) do
			tinsert(dns_table, v)
		end
	end
	local OLD_SERVER = api.uci_get(api.c_config, "@global[0]", "dnsmasq_servers")
	if OLD_SERVER and #OLD_SERVER > 0 then
		for k, v in ipairs(OLD_SERVER) do
			tinsert(dns_table, v)
		end
		api.uci_del_c("@global[0]", "dnsmasq_servers")
		api.uci_save_c(true)
	end
	if dns_table and #dns_table > 0 then
		api.uci_set("dhcp", "@dnsmasq[0]", "server", dns_table)
		api.uci_save(nil, "dhcp", true)
	end
end

local function stretch()
	local dnsmasq_server = api.uci_get("dhcp", "@dnsmasq[0]", "server")
	local dnsmasq_noresolv = api.uci_get("dhcp", "@dnsmasq[0]", "noresolv")
	local _flag
	if dnsmasq_server and #dnsmasq_server > 0 then
		for k, v in ipairs(dnsmasq_server) do
			if not v:find("/") then
				_flag = true
			end
		end
	end
	if not _flag and dnsmasq_noresolv == "1" then
		api.uci_del("dhcp", "@dnsmasq[0]", "noresolv")
		local RESOLVFILE = "/tmp/resolv.conf.d/resolv.conf.auto"
		if (fs.stat(RESOLVFILE, "size") or 0) == 0 then
			RESOLVFILE = "/tmp/resolv.conf.auto"
		end
		api.uci_set("dhcp", "@dnsmasq[0]", "resolvfile", RESOLVFILE)
		api.uci_save(nil, "dhcp", true)
	end
end

local function restart(var)
	local LOG = var["-LOG"]
	sys.call("/etc/init.d/dnsmasq restart >/dev/null 2>&1")
	if LOG == "1" then
		api.log("重启 dnsmasq 服务")
	end
end

local function logic_restart(var)
	local LOG = var["-LOG"]
	local DEFAULT_DNS = api.get_cache_var("DEFAULT_DNS")
	if DEFAULT_DNS then
		backup_servers()
		local dns_table = {}
		local dnsmasq_server = api.uci_get("dhcp", "@dnsmasq[0]", "server")
		if dnsmasq_server and #dnsmasq_server > 0 then
			for k, v in ipairs(dnsmasq_server) do
				if v:find("/") then
					tinsert(dns_table, v)
				end
			end
			api.uci_set("dhcp", "@dnsmasq[0]", "server", dns_table)
			api.uci_save(nil, "dhcp", true)
		end
	end
	local status = sys.call("/etc/init.d/dnsmasq restart >/dev/null 2>&1")
	if DEFAULT_DNS then
		restore_servers()
	end
	if status ~= 0 then
		os.exit(1)
	end
	if LOG == "1" then
		api.log("重启 dnsmasq 服务")
	end
end

local function copy_instance(LISTEN_PORT, TMP_DNSMASQ_PATH)
	local conf_lines = {}
	local DEFAULT_DNSMASQ_CFGID = nil
	api.uci:foreach("dhcp", "dnsmasq", function(s)
		DEFAULT_DNSMASQ_CFGID = s[".name"]
		return false
	end)
	local conf_file = (DEFAULT_DNSMASQ_CFGID and DEFAULT_DNSMASQ_CFGID ~= "") and ("/var/etc/dnsmasq.conf." .. DEFAULT_DNSMASQ_CFGID) or nil

	local retry = conf_file and 5 or 0
	while conf_file and not fs.access(conf_file) and retry > 0 do
		api.nixio.nanosleep(1, 0)
		retry = retry - 1
	end

	if conf_file and fs.access(conf_file) then
		for line in io.lines(conf_file) do
			local filter
			if line:find("kwall", 1, true) or line:find("passwall", 1, true) then filter = true end
			if line:find("^enable%-ubus") or line:find("^ubus%-priv") then filter = true end
			if line:find("^dhcp%-") then filter = true end
			if line:find("server=") == 1 then filter = true end
			if line:find("port=") == 1 then filter = true end
			if line:find("min%-cache%-ttl") == 1 then filter = true end
			if line:find("conf%-dir=") == 1 then
				filter = true
				local tmp_path = line:sub(1 + #"conf-dir="):match("^[^,%s]+")
				if tmp_path then
					tmp_path = tmp_path:gsub("/+$", "")
					if tmp_path ~= "" and fs.stat(tmp_path, "type") == "dir" then
						tinsert(conf_lines, "conf-dir=" .. tmp_path .. ",*.overall")
					end
				end
			end
			if line:find("address=") == 1 or (line:find("server=") == 1 and line:find("/")) then filter = nil end
			if not filter then
				tinsert(conf_lines, line)
			end
		end
	else
		sys.call("logger -t kwall " .. api.util.shellquote("ERROR: dnsmasq config " .. tostring(conf_file or "dhcp.@dnsmasq[0]") .. " not found! DNS hijacking will fail."))
	end

	local adb_dnsdir = api.uci_get("adblock", "global", "adb_dnsdir")
	if type(adb_dnsdir) == "string" and adb_dnsdir ~= "" then
		adb_dnsdir = adb_dnsdir:gsub("/+$", "")
		if adb_dnsdir ~= "" and fs.stat(adb_dnsdir, "type") == "dir" then
			tinsert(conf_lines, "conf-dir=" .. adb_dnsdir .. ",*.overall")
		end
	end
	tinsert(conf_lines, "port=" .. LISTEN_PORT)
	if TMP_DNSMASQ_PATH then
		api.remove(TMP_DNSMASQ_PATH .. "/*kwall*")
	end
	return conf_lines
end

local compute_overall_sig

local function add_rule(var)
	local FLAG = var["-FLAG"]
	local TMP_DNSMASQ_PATH = var["-TMP_DNSMASQ_PATH"]
	local DNSMASQ_CONF_FILE = var["-DNSMASQ_CONF_FILE"]
	local LISTEN_PORT = var["-LISTEN_PORT"]
	local DEFAULT_DNS = var["-DEFAULT_DNS"]
	local TUN_DNS = var["-TUN_DNS"]
	local CHINADNS_DNS = var["-CHINADNS_DNS"]

	local CACHE_DNS_PATH = api.CACHE_PATH .. "/dnsmasq_" .. FLAG
	api.remove(CACHE_DNS_PATH .. "*")

	local upstream_dns = (CHINADNS_DNS and CHINADNS_DNS ~= "0") and CHINADNS_DNS or TUN_DNS

	if DNSMASQ_CONF_FILE ~= "nil" then
		local conf_lines = {}
		if LISTEN_PORT then
			conf_lines = copy_instance(LISTEN_PORT, TMP_DNSMASQ_PATH)
			local hosts = api.CACHE_PATH .. "/dhcp-hosts"
			sys.call("touch " .. api.util.shellquote(hosts))
			tinsert(conf_lines, "addn-hosts=" .. hosts)
		end
		if upstream_dns and upstream_dns ~= "" then
			tinsert(conf_lines, "server=/use-application-dns.net/")
			tinsert(conf_lines, "server=/_dns.resolver.arpa/")
			local ok_su, simple_util = pcall(require, "luci.kwall.util_simple_shunt")
			local raw_ov = api.uci_get_c("@global[0]", "dns_overrides")
			if ok_su and simple_util and simple_util.parse_dns_overrides and raw_ov and raw_ov ~= "" then
				local ov = simple_util.parse_dns_overrides(raw_ov)
				for _, e in ipairs((ov and ov.entries) or {}) do
					local all_d = {}
					for _, d in ipairs(e.exact or {}) do all_d[#all_d + 1] = d end
					for _, d in ipairs(e.suffix or {}) do all_d[#all_d + 1] = d end
					if e.kind == "hosts" then
						for _, d in ipairs(e.exact or {}) do
							for _, ip in ipairs(e.ips or {}) do
								tinsert(conf_lines, string.format("host-record=%s,%s", d, ip))
							end
						end
					elseif e.kind == "hosts_suffix" then
						for _, d in ipairs(all_d) do
							for _, ip in ipairs(e.ips or {}) do
								tinsert(conf_lines, string.format("address=/%s/%s", d, ip))
							end
						end
					elseif e.kind == "cname" and e.cname_target and e.cname_target ~= "" then
						for _, d in ipairs(e.exact or {}) do
							if d ~= e.cname_target then
								tinsert(conf_lines, string.format("cname=%s,%s", d, e.cname_target))
							end
						end
					elseif e.kind == "rcode" then
						for _, d in ipairs(all_d) do
							tinsert(conf_lines, string.format("address=/%s/", d))
						end
					elseif e.kind == "server" and e.proto == "udp" and e.via ~= "proxy" and api.is_ip(e.host) then
						local srv_s = e.host .. ((e.port and tonumber(e.port) ~= 53) and ("#" .. tostring(e.port)) or "")
						for _, d in ipairs(all_d) do
							tinsert(conf_lines, string.format("server=/%s/%s", d, srv_s))
						end
					end
				end
			end
			local srv_count = 0
			for s in string.gmatch(upstream_dns, '[^' .. "," .. ']+') do
				s = api.trim(s)
				if s ~= "" then
					srv_count = srv_count + 1
					tinsert(conf_lines, string.format("server=%s", s))
				end
			end
			if srv_count > 1 then
				tinsert(conf_lines, "all-servers")
			end
			tinsert(conf_lines, "no-poll")
			tinsert(conf_lines, "no-resolv")
			if FLAG == "default" then
				api.set_cache_var("DEFAULT_DNS", DEFAULT_DNS)
			end
		end
		if #conf_lines > 0 then
			local conf_out = io.open(DNSMASQ_CONF_FILE, "w")
			if conf_out then
				conf_out:write(table.concat(conf_lines, "\n"))
				conf_out:write("\n")
				conf_out:close()
			end
			if LISTEN_PORT then
				local acl_dir = DNSMASQ_CONF_FILE:match("^(.*)/[^/]+$")
				if acl_dir then
					local st_out = io.open(acl_dir .. "/.overall_state", "w")
					if st_out then
						st_out:write("|" .. compute_overall_sig(DNSMASQ_CONF_FILE) .. "\n")
						st_out:close()
					end
				end
			end
		end
	end
end

compute_overall_sig = function(conf_file)
	if not conf_file or not fs.access(conf_file) then
		return ""
	end
	local dirs, seen = {}, {}
	for line in io.lines(conf_file) do
		local d = line:match("^conf%-dir=([^,%s]+),%*%.overall%s*$")
		if d then
			d = d:gsub("/+$", "")
			if d ~= "" and not seen[d] and fs.stat(d, "type") == "dir" then
				seen[d] = true
				dirs[#dirs + 1] = d
			end
		end
	end
	table.sort(dirs)
	local files = {}
	for _, d in ipairs(dirs) do
		local iter = fs.dir(d)
		if iter then
			for entry in iter do
				if entry:sub(-8) == ".overall" then
					local fp = d .. "/" .. entry
					local st = fs.stat(fp)
					if st and st.type == "reg" then
						files[#files + 1] = string.format("%s:%s:%s:%s;", fp, tostring(st.ino or 0), tostring(st.size or 0), tostring(st.mtime or 0))
					end
				end
			end
		end
	end
	table.sort(files)
	return table.concat(files)
end

local function overall_sig(var)
	io.write(compute_overall_sig(var["-DNSMASQ_CONF_FILE"]))
end

local ACTIONS = {
	stretch = stretch,
	restart = restart,
	logic_restart = logic_restart,
	add_rule = add_rule,
	overall_sig = overall_sig,
}

if arg[1] then
	local func = ACTIONS[arg[1]]
	if func then
		func(api.get_function_args(arg))
	end
end
