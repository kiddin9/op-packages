-- Copyright (C) 2026 kiddin9
-- Lazy-loaded RFC 7396 Protected Sing-Box Override Engine
local jsonc = require 'luci.jsonc'
local M = {}

local function is_lua_array(t)
	if type(t) ~= "table" or next(t) == nil then return false end
	local cnt = 0
	for k, _ in pairs(t) do
		if type(k) ~= "number" or k < 1 or math.floor(k) ~= k then
			return false
		end
		cnt = cnt + 1
	end
	return cnt == #t
end

local function deep_clone_tbl(v)
	if type(v) ~= "table" then return v end
	local out = {}
	for k, sub in pairs(v) do
		out[k] = deep_clone_tbl(sub)
	end
	return out
end

local function rfc7396_merge_objects(target, patch)
	if type(patch) ~= "table" or is_lua_array(patch) then
		return deep_clone_tbl(patch)
	end
	if type(target) ~= "table" or is_lua_array(target) then
		target = {}
	end
	for k, pv in pairs(patch) do
		if pv == "__delete__" then
			target[k] = nil
		elseif type(pv) == "table" and not is_lua_array(pv) and (next(pv) ~= nil) then
			target[k] = rfc7396_merge_objects(target[k], pv)
		else
			target[k] = deep_clone_tbl(pv)
		end
	end
	return target
end

local PROTECTED_CORE_OB_TAGS = {
	["direct"] = true,
	["block"] = true,
	["dns-out"] = true,
}

local function merge_tagged_list(orig_list, patch_list, lock_tags)
	if type(patch_list) ~= "table" or not is_lua_array(patch_list) then
		return orig_list
	end
	local res = type(orig_list) == "table" and orig_list or {}
	local by_tag = {}
	for idx, item in ipairs(res) do
		if type(item) == "table" and type(item.tag) == "string" and item.tag ~= "" then
			by_tag[item.tag] = idx
		end
	end
	for _, pitem in ipairs(patch_list) do
		if type(pitem) == "table" and type(pitem.tag) == "string" and pitem.tag ~= "" then
			if not (lock_tags and lock_tags[pitem.tag]) then
				local eidx = by_tag[pitem.tag]
				if eidx then
					if pitem.__delete__ == true then
						table.remove(res, eidx)
						by_tag = {}
						for ni, nit in ipairs(res) do
							if type(nit) == "table" and type(nit.tag) == "string" then by_tag[nit.tag] = ni end
						end
					else
						res[eidx] = rfc7396_merge_objects(res[eidx], pitem)
					end
				elseif pitem.__delete__ ~= true then
					res[#res + 1] = deep_clone_tbl(pitem)
					by_tag[pitem.tag] = #res
				end
			end
		end
	end
	return res
end

local function clone_without_delete_sentinels(v)
	if type(v) ~= "table" then return v end
	if is_lua_array(v) then
		local arr = {}
		for i = 1, #v do
			if v[i] ~= "__delete__" then
				arr[#arr + 1] = clone_without_delete_sentinels(v[i])
			end
		end
		return arr
	end
	local out = {}
	for k, sub in pairs(v) do
		if sub ~= "__delete__" then
			out[k] = clone_without_delete_sentinels(sub)
		end
	end
	return out
end

local function fill_missing_defaults_objects(target, defaults_tbl)
	if type(defaults_tbl) ~= "table" or is_lua_array(defaults_tbl) then
		return target
	end
	if type(target) ~= "table" or is_lua_array(target) then
		return clone_without_delete_sentinels(defaults_tbl)
	end
	for k, v in pairs(defaults_tbl) do
		if v ~= "__delete__" then
			if target[k] == nil then
				target[k] = clone_without_delete_sentinels(v)
			elseif type(v) == "table" and not is_lua_array(v) and type(target[k]) == "table" and not is_lua_array(target[k]) then
				target[k] = fill_missing_defaults_objects(target[k], v)
			end
		end
	end
	return target
end

local function append_missing_tagged_defaults(base_list, defaults_list, protected_set)
	if type(defaults_list) ~= "table" or not is_lua_array(defaults_list) then return base_list end
	local out = type(base_list) == "table" and base_list or {}
	local existing_tags = {}
	for _, item in ipairs(out) do
		if type(item) == "table" and type(item.tag) == "string" and item.tag ~= "" then
			existing_tags[item.tag] = true
		end
	end
	for _, pitem in ipairs(defaults_list) do
		if type(pitem) == "table" and type(pitem.tag) == "string" and pitem.tag ~= "" and pitem.__delete__ ~= true then
			if not (protected_set and protected_set[pitem.tag]) and not existing_tags[pitem.tag] then
				out[#out + 1] = clone_without_delete_sentinels(pitem)
				existing_tags[pitem.tag] = true
			end
		end
	end
	return out
end

function M.apply(config, raw_patch, mode)
	local merge_mode = (tostring(mode or "override") == "defaults") and "defaults" or "override"
	local ok_p, patch = pcall(jsonc.parse, raw_patch)
	if not ok_p or type(patch) ~= "table" or is_lua_array(patch) then
		return config
	end
	-- Snapshot KWall kernel/daemon contract invariants before applying user Merge-Patch
	local saved_inbounds = deep_clone_tbl(config.inbounds)
	local saved_log_output = config.log and config.log.output or nil
	local saved_capi_ctrl = config.experimental and config.experimental.clash_api and config.experimental.clash_api.external_controller or nil
	local saved_capi_sec = config.experimental and config.experimental.clash_api and config.experimental.clash_api.secret or nil
	local saved_core_obs = {}
	for _, ob in ipairs(config.outbounds or {}) do
		if type(ob) == "table" and ob.tag and PROTECTED_CORE_OB_TAGS[ob.tag] then
			saved_core_obs[ob.tag] = deep_clone_tbl(ob)
		end
	end

	-- Extract tag-merged arrays & optional route/dns prepend_rules before generic RFC 7396 merge
	local patch_copy = deep_clone_tbl(patch)
	local patch_obs = patch_copy.outbounds
	local patch_eps = patch_copy.endpoints
	local patch_rsets = (type(patch_copy.route) == "table") and patch_copy.route.rule_set or nil
	local prepend_route_rules = (type(patch_copy.route) == "table" and is_lua_array(patch_copy.route.prepend_rules)) and patch_copy.route.prepend_rules or nil
	local prepend_dns_rules = (type(patch_copy.dns) == "table" and is_lua_array(patch_copy.dns.prepend_rules)) and patch_copy.dns.prepend_rules or nil

	patch_copy.inbounds = nil
	patch_copy.outbounds = nil
	patch_copy.endpoints = nil
	if type(patch_copy.route) == "table" then
		patch_copy.route.rule_set = nil
		patch_copy.route.prepend_rules = nil
		if next(patch_copy.route) == nil then patch_copy.route = nil end
	end
	if type(patch_copy.dns) == "table" then
		patch_copy.dns.prepend_rules = nil
		if next(patch_copy.dns) == nil then patch_copy.dns = nil end
	end

	if merge_mode == "defaults" then
		config = fill_missing_defaults_objects(config, patch_copy)
		if patch_obs then
			config.outbounds = append_missing_tagged_defaults(config.outbounds, patch_obs, PROTECTED_CORE_OB_TAGS)
		end
		if patch_eps then
			config.endpoints = append_missing_tagged_defaults(config.endpoints, patch_eps, nil)
		end
		if patch_rsets and type(config.route) == "table" then
			config.route.rule_set = append_missing_tagged_defaults(config.route.rule_set, patch_rsets, nil)
		end
	else
		config = rfc7396_merge_objects(config, patch_copy)
		if patch_obs then
			config.outbounds = merge_tagged_list(config.outbounds, patch_obs, PROTECTED_CORE_OB_TAGS)
		end
		if patch_eps then
			config.endpoints = merge_tagged_list(config.endpoints, patch_eps, nil)
		end
		if patch_rsets and type(config.route) == "table" then
			config.route.rule_set = merge_tagged_list(config.route.rule_set, patch_rsets, nil)
		end
	end
	if prepend_route_rules and type(config.route) == "table" and type(config.route.rules) == "table" then
		local insert_idx = 1
		while insert_idx <= #config.route.rules do
			local act = config.route.rules[insert_idx] and config.route.rules[insert_idx].action
			if act == "sniff" or act == "hijack-dns" then
				insert_idx = insert_idx + 1
			else
				break
			end
		end
		for i = #prepend_route_rules, 1, -1 do
			table.insert(config.route.rules, insert_idx, deep_clone_tbl(prepend_route_rules[i]))
		end
	end
	if prepend_dns_rules and type(config.dns) == "table" and type(config.dns.rules) == "table" then
		for i = #prepend_dns_rules, 1, -1 do
			table.insert(config.dns.rules, 1, deep_clone_tbl(prepend_dns_rules[i]))
		end
	end

	-- Unconditionally restore KWall kernel/daemon contract invariants
	config.inbounds = saved_inbounds
	if saved_log_output then
		config.log = type(config.log) == "table" and config.log or {}
		config.log.output = saved_log_output
	end
	if saved_capi_ctrl then
		config.experimental = type(config.experimental) == "table" and config.experimental or {}
		config.experimental.clash_api = type(config.experimental.clash_api) == "table" and config.experimental.clash_api or {}
		config.experimental.clash_api.external_controller = saved_capi_ctrl
		config.experimental.clash_api.secret = saved_capi_sec
	end
	config.outbounds = type(config.outbounds) == "table" and config.outbounds or {}
	for tag, orig_ob in pairs(saved_core_obs) do
		local restored = false
		for idx, ob in ipairs(config.outbounds) do
			if type(ob) == "table" and ob.tag == tag then
				config.outbounds[idx] = orig_ob
				restored = true
				break
			end
		end
		if not restored then
			config.outbounds[#config.outbounds + 1] = orig_ob
		end
	end
	return config
end

function M.parse_steps(raw_steps)
	if type(raw_steps) ~= "string" then
		if type(raw_steps) == "table" then return raw_steps end
		return {}
	end
	local s = raw_steps:match("^%s*(.-)%s*$") or ""
	if s == "" or s:sub(1, 1) ~= "[" then
		return {}
	end
	local ok_p, arr = pcall(jsonc.parse, s)
	if not ok_p or type(arr) ~= "table" or not is_lua_array(arr) then
		return {}
	end
	local out = {}
	for i, it in ipairs(arr) do
		if type(it) == "table" then
			local jraw = type(it.json) == "string" and (it.json:match("^%s*(.-)%s*$") or "") or ""
			if type(it.patch) == "table" and jraw == "" then
				jraw = jsonc.stringify(it.patch) or ""
			end
			out[#out + 1] = {
				id = tostring(it.id or ("step_" .. tostring(i))),
				name = tostring(it.name or ("Step #" .. tostring(i))),
				enabled = (it.enabled ~= false and it.enabled ~= 0 and it.enabled ~= "0"),
				mode = (tostring(it.mode or "") == "defaults") and "defaults" or ((tostring(it.mode or "") == "override") and "override" or nil),
				json = jraw,
			}
		end
	end
	return out
end

function M.apply_pipeline(config, raw_steps, raw_legacy_patch, default_mode)
	local fallback_mode = (tostring(default_mode or "override") == "defaults") and "defaults" or "override"
	local steps = M.parse_steps(raw_steps)
	local applied_count = 0
	for _, st in ipairs(steps) do
		if st.enabled and type(st.json) == "string" and st.json:sub(1, 1) == "{" then
			config = M.apply(config, st.json, st.mode or fallback_mode)
			applied_count = applied_count + 1
		end
	end
	local leg = type(raw_legacy_patch) == "string" and (raw_legacy_patch:match("^%s*(.-)%s*$") or "") or ""
	if leg ~= "" and leg:sub(1, 1) == "{" then
		config = M.apply(config, leg, fallback_mode)
		applied_count = applied_count + 1
	end
	return config, applied_count
end

return M
