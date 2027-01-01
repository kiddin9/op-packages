-- Copyright (C) 2026 kiddin9
-- Lazy-loaded KWall API extension module (transparently mounted into luci.kwall.api)
local _M = require "luci.kwall.api"
local com = _M._com
local is_placeholder_node_addr = _M._is_placeholder_node_addr
setfenv(1, _M)

local function is_cbi_fval_empty(v)
	if v == nil or v == false then return true end
	if type(v) == "string" then return trim(v) == "" end
	if type(v) == "table" then
		for _, item in ipairs(v) do
			if trim(tostring(item or "")) ~= "" then
				return false
			end
		end
		return true
	end
	return false
end

function cbi_dep_satisfied(self, section, _visited)
	if type(self) ~= "table" or type(self.deps) ~= "table" or #self.deps == 0 then
		return true
	end
	_visited = _visited or {}
	if _visited[self] then return true end
	_visited[self] = true

	local cbi = require "luci.cbi"
	for _, d in ipairs(self.deps) do
		local kv = (type(d) == "table" and type(d.deps) == "table") and d.deps or d
		if type(kv) == "table" then
			local clause_ok = true
			for k, expected in pairs(kv) do
				if type(k) == "string" and k:sub(1, 1) ~= "!" then
					local lookup_k = (k:sub(1, 1) == "^") and k:sub(2) or k
					local fld = self.section and self.section.fields and (
						self.section.fields[lookup_k]
						or (self.option_prefix and self.section.fields[self.option_prefix .. lookup_k])
					) or nil
					if not fld then
						if lookup_k:find(".", 1, true) and self.map and type(self.map.formvalue) == "function" then
							local rv = self.map:formvalue("cbid" .. lookup_k)
							if tostring(rv or "") ~= tostring(expected) then
								clause_ok = false
								break
							end
						else
							clause_ok = false
							break
						end
					else
						local parent_active = cbi_dep_satisfied(fld, section, _visited)
						if util.instanceof(fld, cbi.Flag) then
							local is_on = false
							if parent_active then
								local cbe_name = "cbi.cbe." .. tostring(fld.config) .. "." .. tostring(section) .. "." .. tostring(fld.option)
								local has_cbe = (self.map and type(self.map.formvalue) == "function") and (self.map:formvalue(cbe_name) ~= nil) or false
								local fv = fld:formvalue(section)
								local dis_v = tostring(fld.disabled or "0")
								if has_cbe or fv ~= nil then
									is_on = (fv ~= nil and fv ~= false and tostring(fv) ~= "" and tostring(fv) ~= dis_v)
								else
									local cv = (not fld.rawhtml) and fld:cfgvalue(section) or nil
									local eff = (cv ~= nil) and tostring(cv) or tostring(fld.default or dis_v)
									is_on = (eff ~= "" and eff ~= dis_v)
								end
							end
							local want_on
							if type(expected) == "boolean" then
								want_on = expected
							else
								local es = tostring(expected or "")
								want_on = (es ~= "" and es ~= tostring(fld.disabled or "0") and es ~= "false")
							end
							if is_on ~= want_on then
								clause_ok = false
								break
							end
						else
							local av = nil
							if parent_active then
								av = fld:formvalue(section)
								if av == nil then
									av = (not fld.rawhtml) and fld:cfgvalue(section) or nil
								end
								if av == nil then
									av = fld.default
								end
							end
							if type(expected) == "boolean" then
								local non_empty = not is_cbi_fval_empty(av)
								if non_empty ~= expected then
									clause_ok = false
									break
								end
							elseif type(av) == "table" then
								local found = false
								for _, item in ipairs(av) do
									if tostring(item) == tostring(expected) then
										found = true
										break
									end
								end
								if not found then
									clause_ok = false
									break
								end
							else
								if tostring(av or "") ~= tostring(expected) then
									clause_ok = false
									break
								end
							end
						end
					end
				end
			end
			if kv["!reverse"] then
				clause_ok = not clause_ok
			end
			if clause_ok then
				_visited[self] = nil
				return true
			end
		end
	end
	_visited[self] = nil
	return false
end

function set_default_cbi()
	local cbi = require "luci.cbi"
	if not cbi._kwl_default_cbi_patched then
	cbi._kwl_default_cbi_patched = true
	--Map
	local Map = cbi.Map
	local default_init = Map.__init__
	local default_get = Map.get
	local default_set = Map.set
	local default_del = Map.del
	local default_map_parse = Map.parse
	function Map.__init__(self, config, ...)
		if not config then config = c_config end
		if config == c_config and finded_com("sing-box") and not uci_get_c("simpleshunt") then
			local ok_su, su = pcall(require, "luci.kwall.util_simple_shunt")
			if ok_su and su and su.ensure_singleton_shunt then
				pcall(su.ensure_singleton_shunt)
			end
		end
		default_init(self, config, ...)
		self.api = require "luci.kwall.api"
		if is_js_luci() == true then
			self.apply_on_parse = false
			self.is_js_luci = true
		end
	end
	function Map.get(self, section, option)
		local real_sec = section and resolve_uci_section(self.uci, self.config, section, false) or section
		return default_get(self, real_sec, option)
	end
	function Map.set(self, section, option, value)
		local real_sec = section and resolve_uci_section(self.uci, self.config, section, true) or section
		if option ~= nil and type(value) ~= "table" then
			local cur = default_get(self, real_sec, option)
			if cur ~= nil and type(cur) ~= "table" and tostring(cur) == tostring(value) then
				return true
			end
		end
		return default_set(self, real_sec, option, value)
	end
	function Map.del(self, section, option)
		local real_sec = section and resolve_uci_section(self.uci, self.config, section, false) or section
		if option ~= nil and default_get(self, real_sec, option) == nil then
			return false
		end
		return default_del(self, real_sec, option)
	end
	if type(default_map_parse) == "function" then
		function Map.parse(self, readinput, ...)
			local http = require "luci.http"
			for _, child in ipairs(self.children or {}) do
				if child and child.addremove and child.extedit and type(child.sectiontype) == "string" and type(child.create) == "function" then
					local cts_key = "cbi.cts." .. tostring(self.config) .. "." .. child.sectiontype .. "."
					if http.formvalue(cts_key) ~= nil then
						child:create()
						return self.state
					end
				end
			end
			local st = default_map_parse(self, readinput, ...)
			if self.pw_ephemeral_draft and readinput ~= false and http.formvalue("cbi.submit") then
				if self.save ~= false then
					self.changed = true
					self.uci:save(self.config)
					if st == cbi.FORM_UNCHANGED and cbi.FORM_CHANGED then
						self.state = cbi.FORM_CHANGED
						st = self.state
					end
				else
					self.changed = false
					if cbi.FORM_INVALID then
						self.state = cbi.FORM_INVALID
						st = self.state
					end
				end
			end
			return st
		end
	end
	function Map.foreach(self, stype, func)
		self.uci:foreach(self.config, stype, func)
	end
	function Map.template_path(self, template)
		return appname .. template
	end
	function Map.appendTemplate(self, template, data)
		local obj = cbi.Template(self:template_path(template))
		obj.map = self
		if data and next(data) then
			for k, v in pairs(data) do
				obj[k] = v
			end
		end
		self:append(obj)
		return obj
	end

	--AbstractSection
	local AbstractSection = cbi.AbstractSection
	function AbstractSection.appendTemplate(self, template, data)
		local obj = cbi.Template(self.map:template_path(template))
		obj.map = self.map
		obj.section = self
		if data and next(data) then
			for k, v in pairs(data) do
				obj[k] = v
			end
		end
		self:append(obj)
		return obj
	end

	--Table
	local Table = cbi.Table
	local default_table_init = Table.__init__
	function Table.__init__(self, form, ...)
		default_table_init(self, form, ...)
		self.map.api = form.api
	end

	--TextValue
	local TextValue = cbi.TextValue
	local default_tval_init = TextValue.__init__
	function TextValue.__init__(self, ...)
		default_tval_init(self, ...)
		self.template = appname .. "/cbi/tvalue"
	end


	-- Skip writing unmodified default values into UCI when option is currently nil in UCI (and not forcewrite),
	-- while strictly enforcing conditional required-field & empty-value validation for active visible fields.
	local function precheck_cbi_value_parse(self, section, novld)
		if novld or not section or not self.map or util.instanceof(self, cbi.Flag) or util.instanceof(self, cbi.DummyValue) then
			return false
		end
		if type(self.deps) == "table" and #self.deps > 0 and not cbi_dep_satisfied(self, section) then
			if self.rmempty or self.optional then
				self:remove(section)
			end
			return true
		end
		local fval_chk = self:formvalue(section)
		if is_cbi_fval_empty(fval_chk) and (self.pw_validate_empty or (not self.rmempty and not self.optional)) then
			if type(self.validate) == "function" then
				local v_res, v_err = self:validate("", section)
				if v_res == nil then
					self:add_error(section, "invalid", v_err)
					self.map.save = false
					return true
				elseif is_cbi_fval_empty(v_res) then
					self:remove(section)
					return true
				else
					self:write(section, v_res)
					self.map.changed = true
					return true
				end
			else
				self:add_error(section, "missing")
				self.map.save = false
				return true
			end
		end
		return false
	end

	local AbstractValue = cbi.AbstractValue
	local default_absval_parse = AbstractValue and AbstractValue.parse
	if AbstractValue and type(default_absval_parse) == "function" then
		function AbstractValue.parse(self, section, novld)
			if section and self.map and not util.instanceof(self, cbi.Flag) and not util.instanceof(self, cbi.DummyValue) then
				if precheck_cbi_value_parse(self, section, novld) then
					return
				end
				if not self.forcewrite and not self.map.pw_ephemeral_draft then
					local fval = self:formvalue(section)
					if type(fval) == "string" and fval ~= "" then
						local opt_key = self.rewrite_option or self.config_option or self.option
						if type(opt_key) == "string" and opt_key ~= "" then
							local raw_stored = (opt_key:sub(1, 1) ~= "_") and self.map:get(section, opt_key) or nil
							if raw_stored ~= nil then
								if type(raw_stored) ~= "table" and tostring(raw_stored) == fval then
									return
								end
							else
								local cv = (not self.rawhtml) and self:cfgvalue(section) or nil
								local eff_def = (cv ~= nil) and cv or self.default
								if eff_def ~= nil and type(eff_def) ~= "table" and fval == tostring(eff_def) then
									return
								end
							end
						end
					end
				end
			end
			return default_absval_parse(self, section, novld)
		end
	end

	for _, sub_cls in ipairs({ cbi.DynamicList, cbi.FileUpload, cbi.MultiValue, cbi.ListValue, cbi.TextValue, cbi.Value }) do
		if type(sub_cls) == "table" then
			local own_parse = rawget(sub_cls, "parse")
			if type(own_parse) == "function" and own_parse ~= AbstractValue.parse then
				sub_cls.parse = function(self, section, novld, ...)
					if precheck_cbi_value_parse(self, section, novld) then
						return
					end
					return own_parse(self, section, novld, ...)
				end
			end
		end
	end

	local Flag = cbi.Flag
	local default_flag_parse = Flag and Flag.parse
	if Flag and type(default_flag_parse) == "function" then
		function Flag.parse(self, section, novld)
			if not self.forcewrite and section and self.map then
				local cbe_name = "cbi.cbe." .. tostring(self.config) .. "." .. tostring(section) .. "." .. tostring(self.option)
				local has_cbe = (type(self.map.formvalue) == "function") and (self.map:formvalue(cbe_name) ~= nil) or false
				local raw_fv = self:formvalue(section)
				if has_cbe or raw_fv ~= nil then
					local dis_v = tostring(self.disabled or "0")
					local en_v = tostring(self.enabled or "1")
					local is_on = (raw_fv ~= nil and raw_fv ~= false and tostring(raw_fv) ~= "" and tostring(raw_fv) ~= dis_v)
					local fval = is_on and en_v or dis_v
					local opt_key = self.rewrite_option or self.config_option or self.option
					if type(opt_key) == "string" and opt_key ~= "" then
						local raw_stored = (opt_key:sub(1, 1) ~= "_") and self.map:get(section, opt_key) or nil
						if raw_stored ~= nil then
							if tostring(raw_stored) == fval then
								return
							end
						else
							local cv = (not self.rawhtml) and self:cfgvalue(section) or nil
							local eff_def = (cv ~= nil) and tostring(cv) or tostring(self.default or dis_v)
							if fval == eff_def then
								return
							end
						end
					end
				end
			end
			return default_flag_parse(self, section, novld)
		end
	end

	--DynamicList
	local DynamicList = cbi.DynamicList
	function DynamicList.write(self, section, value)
		local new_t = {}
		if type(value) == "table" then
			new_t = table_remove_duplicates(value)
		else
			new_t = { value }
		end
		local new_val
		if self.cast == "string" then
			new_val = table.concat(new_t, " ")
		else
			new_val = new_t
		end
		return cbi.AbstractValue.write(self, section, new_val)
	end

	end
	--HideValue (injected into both luci.cbi and caller CBI fenv to prevent cold-start nil crash)
	local HideValue = cbi.HideValue
	if not HideValue then
		HideValue = util.class(cbi.DummyValue)
		function HideValue.__init__(self, ...)
			cbi.DummyValue.__init__(self, ...)
			self.template = self.map:template_path("/cbi/hidevalue")
			self.value = "1"
		end
		cbi.HideValue = HideValue
	end
	local ok_env, caller_env = pcall(getfenv, 2)
	if ok_env and type(caller_env) == "table" and caller_env ~= _G then
		rawset(caller_env, "HideValue", HideValue)
	end
end

-- Preview overrides cfgvalue only for the current GET render; POST rebuilds controls against real UCI values.
function cbi_preview(option, key, choices)
	local http = require "luci.http"
	local section = option.section.section
	if http.getenv("REQUEST_METHOD") ~= "GET" or http.formvalue("cbi.submit") then
		return option:formvalue(section) or option:cfgvalue(section)
	end
	local value = http.formvalue("pw_" .. key)
	if type(value) == "string" and (not choices or choices[value]) then
		option.cfgvalue = function() return value end
		return value, true
	end
	return option:cfgvalue(section)
end

function cbi_preview_protocol(s, parent)
	local option = s.fields.protocol
	local choices = {}
	for _, key in ipairs(option.keylist or {}) do choices[key] = true end
	local protocol, preview = cbi_preview(option, "protocol", choices)
	if not choices[protocol] then protocol = option.keylist and option.keylist[1] or protocol end
	if parent and type(parent.val) == "table" then
		parent.val.protocol = protocol
	end
	return protocol, preview
end

function set_type_cbi(s)
	local cbi = require "luci.cbi"
	local s1 = s.parent
	function s.option(s_self, class, option, ...)
		local obj  = class(s_self.map, s_self, option, ...)
		obj.config_option = option
		obj.option_prefix = s_self.option_prefix
		obj.option = s_self.option_prefix .. option
		obj.cfgvalue = function(self, section)
			local v
			if self.rewrite_option then
				v = self.map:get(section, self.rewrite_option)
			else
				v = self.map:get(section, self.config_option)
			end
			if util.instanceof(self, cbi.MultiValue) then
				if v and self.cast == "table" then
					return table.concat(v, " ")
				end
			end
			return v
		end
		obj.write = function(self, section, value)
			if s1.fields["type"]:formvalue(s_self.section) == s_self.type_name then
				local new_val = value
				if util.instanceof(self, cbi.DynamicList) then
					local new_t = {}
					if type(value) == "table" then
						new_t = table_remove_duplicates(value)
					else
						new_t = { value }
					end
					if self.cast == "string" then
						new_val = table.concat(new_t, " ")
					else
						new_val = new_t
					end
				end
				if util.instanceof(self, cbi.MultiValue) then
					local new_t = {}
					if type(value) == "table" then
						new_t = table_remove_duplicates(value)
					else
						string.gsub(value, '[^' .. " " .. ']+', function(v)
							new_t[#new_t + 1] = v
						end)
					end
					if self.cast == "string" then
						new_val = table.concat(new_t, " ")
					else
						new_val = new_t
					end
				end
				if self.rewrite_option then
					self.map:set(section, self.rewrite_option, new_val)
				else
					self.map:set(section, self.config_option, new_val)
				end
			end
		end
		obj.remove = function(self, section)
			if s1.fields["type"]:formvalue(s_self.section) == s_self.type_name then
				if self.rewrite_option then
					self.map:del(section, self.rewrite_option)
				else
					self.map:del(section, self.config_option)
				end
			end
		end
		obj.deplist2json = function(self, section, deplist)
			local deps, i, d = { }
			if type(self.deps) == "table" then
				if not next(self.deps) then
					self:depends({ type = s.type_name })
				end
				local list = deplist or self.deps
				for i, d in ipairs(list) do
					if s.type_name and not d["type"] then
						d["type"] = s.type_name
					end
					local a, k, v = { }
					for k, v in pairs(d) do
						if k:find("!", 1, true) then
							a[k] = v
						elseif k:find("^", 1, true) then
							a[k:sub(2)] = v
						elseif k:find(".", 1, true) then
							a['cbid%s' % k] = v
						elseif s_self.fields[k] then
							a['cbid.%s.%s.%s' %{ self.config, section, s_self.fields[k].option }] = v
						else
							a['cbid.%s.%s.%s' %{ self.config, section, k }] = v
						end
					end
					deps[#deps+1] = a
				end
			end
			return util.serialize_json(deps)
		end
		s_self:append(obj)
		s_self.fields[option] = obj
		return obj
	end
end

function type_cbi_section(s, s2)
	if not s2.fields.protocol and s.fields and s.fields.type and type(s.fields.type.write) == "function" then
		local type_option = s.fields.type
		local write_type = type_option.write
		function type_option.write(self, section, value)
			if value == s2.type_name then
				self.map:del(section, "protocol")
			end
			return write_type(self, section, value)
		end
	end
	for i, v in ipairs(s2.children) do
		local o = s2.children[i]
		o.section = s
		s:append(o)
		s.fields[o.option] = o
		if o.config_option and not s.fields[o.config_option] then
			s.fields[o.config_option] = o
		end
	end
end


function is_ephemeral_draft_id(sec_id, prefix)
	if type(sec_id) ~= "string" or sec_id == "" then return false end
	local pfx = tostring(prefix or "new_")
	if sec_id:sub(1, #pfx) ~= pfx then return false end
	local rest = sec_id:sub(#pfx + 1)
	return (#rest >= 3 and #rest <= 32 and rest:match("^[A-Za-z0-9_]+$") ~= nil)
end

-- Zero-Pre-Write Transactional Ephemeral Draft Overlay for LuCI CBI NamedSection pages.
-- Compatible with BOTH classic libuci C cursors AND modern OpenWrt/Kwrt rpcd ubus("uci") cursors:
--   * GET render: 0 calls to real_uci:section / add / set / delete / save.
--   * POST with any validation error (m.save == false): 0 calls to real_uci:section / add / set / delete / save.
--   * POST with all fields valid (m.save ~= false): materializes section + buffered options atomically inside uci:save().
function prepare_ephemeral_cbi_draft(m, sec_id, stype, defaults, opts)
	if not m or type(sec_id) ~= "string" or sec_id == "" or type(stype) ~= "string" or stype == "" then
		return false
	end
	local real_uci = m.uci
	if not real_uci then return false end
	if real_uci:get(m.config, sec_id) then
		return false
	end

	opts = type(opts) == "table" and opts or {}
	local function copy_val(v)
		if type(v) ~= "table" then return v end
		local t = {}
		for i, item in ipairs(v) do t[i] = item end
		for k, item in pairs(v) do
			if type(k) ~= "number" then t[k] = item end
		end
		return t
	end

	local draft_tbl = {
		[".type"] = stype,
		[".name"] = sec_id,
		[".anonymous"] = false,
	}
	if type(defaults) == "table" then
		for k, v in pairs(defaults) do
			if type(k) == "string" and k:sub(1, 1) ~= "." and v ~= nil and v ~= "" then
				draft_tbl[k] = copy_val(v)
			end
		end
	end

	local committed = false
	local other_ops = {}
	local other_overlay = {}

	local function record_other_set(cfg, sec, opt, val, is_list)
		other_ops[#other_ops + 1] = { op = is_list and "set_list" or "set", cfg = cfg, sec = sec, opt = opt, val = copy_val(val) }
		local key = tostring(cfg) .. "\0" .. tostring(sec)
		other_overlay[key] = other_overlay[key] or {}
		other_overlay[key][opt] = copy_val(val)
	end

	local function record_other_del(cfg, sec, opt)
		other_ops[#other_ops + 1] = { op = "delete", cfg = cfg, sec = sec, opt = opt }
		local key = tostring(cfg) .. "\0" .. tostring(sec)
		if opt then
			other_overlay[key] = other_overlay[key] or {}
			other_overlay[key][opt] = "__deleted__"
		else
			other_overlay[key] = "__sec_deleted__"
		end
	end

	local function materialize_into_real_uci()
		if committed then return true end
		if m.save == false then return false end
		committed = true
		m.pw_ephemeral_draft = false
		m.changed = true

		real_uci:section(m.config, stype, sec_id)
		local keys = {}
		for k, _ in pairs(draft_tbl) do
			if type(k) == "string" and k:sub(1, 1) ~= "." then
				keys[#keys + 1] = k
			end
		end
		table.sort(keys)
		for _, k in ipairs(keys) do
			local v = draft_tbl[k]
			if type(v) == "table" then
				if #v > 0 then
					if type(real_uci.set_list) == "function" then
						real_uci:set_list(m.config, sec_id, k, v)
					else
						real_uci:set(m.config, sec_id, k, v)
					end
				end
			elseif v ~= nil and tostring(v) ~= "" then
				real_uci:set(m.config, sec_id, k, tostring(v))
			end
		end

		for _, item in ipairs(other_ops) do
			if item.op == "set_list" then
				if type(real_uci.set_list) == "function" then
					real_uci:set_list(item.cfg, item.sec, item.opt, item.val)
				else
					real_uci:set(item.cfg, item.sec, item.opt, item.val)
				end
			elseif item.op == "set" then
				if item.val ~= nil then
					real_uci:set(item.cfg, item.sec, item.opt, item.val)
				else
					real_uci:set(item.cfg, item.sec, item.opt)
				end
			elseif item.op == "delete" then
				if item.opt ~= nil then
					real_uci:delete(item.cfg, item.sec, item.opt)
				else
					real_uci:delete(item.cfg, item.sec)
				end
			end
		end

		if type(opts.on_materialize) == "function" then
			pcall(opts.on_materialize, real_uci, sec_id)
		end
		return true
	end

	local proxy = {}
	function proxy:get(cfg, sec, opt)
		if not committed then
			if cfg == m.config and sec == sec_id then
				if opt == nil then return draft_tbl[".type"] end
				return copy_val(draft_tbl[opt])
			end
			local ov = other_overlay[tostring(cfg) .. "\0" .. tostring(sec)]
			if ov == "__sec_deleted__" then return nil end
			if type(ov) == "table" and opt ~= nil and ov[opt] ~= nil then
				if ov[opt] == "__deleted__" then return nil end
				return copy_val(ov[opt])
			end
		end
		return real_uci:get(cfg, sec, opt)
	end

	function proxy:get_all(cfg, sec)
		if not committed and cfg == m.config then
			if sec == sec_id then
				return copy_val(draft_tbl)
			elseif sec == nil then
				local all = real_uci:get_all(cfg) or {}
				local merged = {}
				for k, v in pairs(all) do merged[k] = v end
				merged[sec_id] = copy_val(draft_tbl)
				return merged
			end
		end
		return real_uci:get_all(cfg, sec)
	end

	function proxy:section(cfg, st, sn, vals)
		if not committed and cfg == m.config and (sn == sec_id or sn == nil) then
			draft_tbl[".type"] = st or stype
			if type(vals) == "table" then
				for k, v in pairs(vals) do
					if type(k) == "string" and k:sub(1, 1) ~= "." then
						draft_tbl[k] = copy_val(v)
					end
				end
			end
			return sec_id
		end
		return real_uci:section(cfg, st, sn, vals)
	end

	function proxy:set(cfg, sec, opt, val)
		if not committed then
			if cfg == m.config and sec == sec_id then
				if val == nil then
					if type(opt) == "string" and opt ~= "" then
						draft_tbl[".type"] = opt
					end
				elseif type(opt) == "string" and opt ~= "" then
					if val == "" then
						draft_tbl[opt] = nil
					else
						draft_tbl[opt] = copy_val(val)
					end
				end
				return true
			end
			record_other_set(cfg, sec, opt, val, type(val) == "table")
			return true
		end
		if val ~= nil then
			return real_uci:set(cfg, sec, opt, val)
		end
		return real_uci:set(cfg, sec, opt)
	end

	function proxy:set_list(cfg, sec, opt, val)
		if not committed then
			local list_v = type(val) == "table" and copy_val(val) or (val ~= nil and { val } or {})
			if cfg == m.config and sec == sec_id then
				if #list_v > 0 then
					draft_tbl[opt] = list_v
				else
					draft_tbl[opt] = nil
				end
				return true
			end
			if #list_v > 0 then
				record_other_set(cfg, sec, opt, list_v, true)
			else
				record_other_del(cfg, sec, opt)
			end
			return true
		end
		if type(real_uci.set_list) == "function" then
			return real_uci:set_list(cfg, sec, opt, val)
		end
		return real_uci:set(cfg, sec, opt, val)
	end

	function proxy:delete(cfg, sec, opt)
		if not committed then
			if cfg == m.config and sec == sec_id then
				if opt ~= nil then
					draft_tbl[opt] = nil
				end
				return true
			end
			record_other_del(cfg, sec, opt)
			return true
		end
		if opt ~= nil then
			return real_uci:delete(cfg, sec, opt)
		end
		return real_uci:delete(cfg, sec)
	end

	function proxy:save(cfg)
		if not committed and (cfg == nil or cfg == m.config) then
			if not materialize_into_real_uci() then
				return false
			end
		end
		if type(real_uci.save) == "function" then
			return real_uci:save(cfg or m.config)
		end
		return true
	end

	function proxy:commit(cfg)
		if not committed and (cfg == nil or cfg == m.config) then
			if not materialize_into_real_uci() then
				return false
			end
		end
		if type(real_uci.commit) == "function" then
			return real_uci:commit(cfg or m.config)
		end
		return true
	end

	setmetatable(proxy, {
		__index = function(_, k)
			local v = real_uci[k]
			if type(v) == "function" then
				return function(_, ...)
					return v(real_uci, ...)
				end
			end
			return v
		end,
	})

	m.uci = proxy
	m.pw_ephemeral_draft = true
	m.pw_ephemeral_sec_id = sec_id
	m.pw_ephemeral_stype = stype
	m.pw_ephemeral_seed_key = opts.seed_key or nil
	return true
end

function return_map(map)
	local cbi = require "luci.cbi"
	local header = cbi.Template(appname .. "/cbi/header")
	header.map = map
	table.insert(map.children, 1, header)
	local footer = cbi.Template(appname .. "/cbi/footer")
	footer.map = map
	map:append(footer)
	return map
end

function get_std_domain(domain)
	domain = trim(domain)
	if domain == "" then return "" end
	-- 含 # → ""
	for i = 1, #domain do
		if domain:byte(i) == 35 then return "" end -- '#'
	end
	local len = #domain
	local si, ei = 1, len
	-- 去前缀 '.'
	while si <= len and domain:byte(si) == 46 do si = si + 1 end
	-- 去后缀 '.'
	while ei >= si and domain:byte(ei) == 46 do ei = ei - 1 end
	if si > ei then return "" end
	domain = domain:sub(si, ei)
	len = #domain
	-- 是否有 '*'
	local star = false
	for i = 1, len do
		if domain:byte(i) == 42 then star = true break end
	end
	if not star then return domain end
	-- 切割 label
	local parts, pstart = {}, 1
	for i = 1, len + 1 do
		local b = (i <= len) and domain:byte(i) or 46 -- '.' 作为结束
		if b == 46 then
			parts[#parts + 1] = domain:sub(pstart, i - 1)
			pstart = i + 1
		end
	end
	-- 从右向左找含 '*' ,并删除包含 '*' 的部分及其左边部分
	for i = #parts, 1, -1 do
		local s = parts[i]
		local has = false
		for j = 1, #s do
			if s:byte(j) == 42 then has = true break end
		end
		if has then
			if i == #parts then return "" end
			local out = parts[i + 1]
			for k = i + 2, #parts do
				out = out .. "." .. parts[k]
			end
			return out
		end
	end
	return domain
end

function format_go_time(input, default)
	input = input and trim(input)
	local N = 0
	if input and input:match("^%d+$") then
		N = tonumber(input)
	elseif input and input ~= "" then
		for value, unit in input:gmatch("(%d+)%s*([hms])") do
			value = tonumber(value)
			if unit == "h" then
				N = N + value * 3600
			elseif unit == "m" then
				N = N + value * 60
			elseif unit == "s" then
				N = N + value
			end
		end
	end
	if N <= 0 then
		return default or "0s"
	end
	local result = ""
	local h = math.floor(N / 3600)
	local m = math.floor(N % 3600 / 60)
	local s = N % 60
	if h > 0 then result = result .. h .. "h" end
	if m > 0 then result = result .. m .. "m" end
	if s > 0 or result == "" then result = result .. s .. "s" end
	return result
end

function match_node_rule(name, rule)
	if not name then return false end
	if not rule or rule == "" then return true end
	-- split rule by || into OR groups
	local function split_or(expr)
		local t = {}
		for part in (expr .. "||"):gmatch("(.-)%|%|") do
			part = trim(part)
			if part ~= "" then
				table.insert(t, part)
			end
		end
		return t
	end
	-- split rule by &&
	local function split_and(expr)
		local t = {}
		for part in (expr .. "&&"):gmatch("(.-)%&%&") do
			part = trim(part)
			if part ~= "" then
				table.insert(t, part)
			end
		end
		return t
	end
	-- match single condition
	local function match_cond(str, cond)
		if cond == "" then
			return true
		end
		-- exclude: !xxx
		if cond:sub(1, 1) == "!" then
			local k = cond:sub(2)
			if k == "" then return true end
			return not str:find(k, 1, true)
		end
		-- prefix: ^xxx
		if cond:sub(1, 1) == "^" then
			local k = cond:sub(2)
			return str:sub(1, #k) == k
		end
		-- suffix: xxx$
		if cond:sub(-1) == "$" then
			local k = cond:sub(1, -2)
			return str:sub(-#k) == k
		end
		-- contains
		return str:find(cond, 1, true) ~= nil
	end
	-- check if all conditions in AND group match
	local function match_and_group(str, group_expr)
		for _, cond in ipairs(split_and(group_expr)) do
			if not match_cond(str, cond) then
				return false
			end
		end
		return true
	end
	-- OR logic: return true if any group matches
	for _, group in ipairs(split_or(rule)) do
		if match_and_group(name, group) then
			return true
		end
	end
	return false
end

function get_batch_nodes(node)
	if type(node) ~= "table" then return {} end
	local raw_grp = node.node_group
	if type(raw_grp) == "table" then
		raw_grp = table.concat(raw_grp, " ")
	end
	raw_grp = trim(tostring(raw_grp or ""))
	local rule_str = trim(tostring(node.node_match_rule or ""))
	local safe_only = (tostring(node.urltest_safe_only or "0") == "1")
	local keep_top = tonumber(node.urltest_keep_top or "0") or 0
	if raw_grp == "" and rule_str == "" and not safe_only and keep_top <= 0 then
		return {}
	end
	local skip_info = (tostring(node.urltest_exclude_info or "1") ~= "0")
	local skip_mult = (tostring(node.urltest_exclude_mult or "0") == "1")
	local self_id = tostring(node[".name"] or node.id or "")

	local allowed_groups = nil
	if raw_grp ~= "" then
		allowed_groups = {}
		for g in raw_grp:gmatch("%S+") do
			local dg = trim(UrlDecode(g)):lower()
			if dg ~= "" then allowed_groups[dg] = true end
		end
		if not next(allowed_groups) then allowed_groups = nil end
	end

	local candidates = {}
	local seen = {}
	for idx, e in ipairs(get_valid_nodes()) do
		local eid = e[".name"]
		if eid and eid ~= self_id and not seen[eid]
			and e.node_type == "normal"
			and (not e.chain_proxy or e.chain_proxy == "" or e.chain_proxy == "warp") then
			local gn = ((e.group and e.group ~= "") and e.group or "default"):lower()
			if not allowed_groups or allowed_groups[gn] then
				local rmk = tostring(e.remarks or "")
				local sec_flag = safe_only and audit_node_security(e) or nil
				if (not skip_info or not is_failover_info_node(rmk))
					and (not skip_mult or not is_high_multiplier_node(rmk))
					and (not safe_only or not (sec_flag and sec_flag.risk ~= nil))
					and match_node_rule(rmk, rule_str) then
					seen[eid] = true
					candidates[#candidates + 1] = {
						id = eid,
						is_fav = (tostring(e.is_fav or "0") == "1"),
						orig_idx = idx,
					}
				end
			end
		end
	end

	-- Apply Keep-Top smart slimming with 3-Layer Cold-Boot Safety Lock:
	-- Layer 1: ★ favorite nodes always pinned first
	-- Layer 2: Fresh measured delays_cache ascending (skipping timed-out nodes when healthy ones exist)
	-- Layer 3: Cold-boot empty /tmp fallback -> preserves UCI order (already sorted fastest-first by r51 workflow)
	if keep_top > 0 and #candidates > keep_top then
		local dcache = read_delays_cache()
		local scache = read_stall_cache and read_stall_cache() or {}
		local now_ts = os.time() or 0
		local fav_list, ok_list, untested_list, fail_list = {}, {}, {}, {}
		for _, c in ipairs(candidates) do
			local d = dcache[c.id]
			local st = scache[c.id]
			local is_stalled = (type(st) == "table" and st.stalled == true and ((now_ts <= 0) or ((now_ts - (tonumber(st.ts) or 0)) <= 21600)))
			local fresh = (type(d) == "table") and ((now_ts <= 0) or ((now_ts - (tonumber(d.ts) or 0)) <= 86400))
			local ms = (not is_stalled and fresh and d.code == "ok" and tonumber(d.ms) and tonumber(d.ms) > 0) and tonumber(d.ms) or nil
			c.ms = ms
			if c.is_fav then
				fav_list[#fav_list + 1] = c
			elseif is_stalled then
				fail_list[#fail_list + 1] = c
			elseif ms then
				ok_list[#ok_list + 1] = c
			elseif fresh and d and d.code and d.code ~= "ok" then
				fail_list[#fail_list + 1] = c
			else
				untested_list[#untested_list + 1] = c
			end
		end
		table.sort(fav_list, function(a, b)
			if (a.ms or 999999) ~= (b.ms or 999999) then return (a.ms or 999999) < (b.ms or 999999) end
			return a.orig_idx < b.orig_idx
		end)
		table.sort(ok_list, function(a, b)
			if a.ms ~= b.ms then return a.ms < b.ms end
			return a.orig_idx < b.orig_idx
		end)
		local picked = {}
		local function push_up_to(lst)
			for _, item in ipairs(lst) do
				if #picked >= keep_top then return end
				picked[#picked + 1] = item.id
			end
		end
		push_up_to(fav_list)
		push_up_to(ok_list)
		push_up_to(untested_list)
		-- Only pull from failed nodes if fav + ok + untested together are empty (never return 0 nodes when candidates > 0!)
		if #picked == 0 then
			push_up_to(fail_list)
		end
		return picked
	end

	local out = {}
	for _, c in ipairs(candidates) do out[#out + 1] = c.id end
	return out
end

function has_node_cycle(start_id, draft_override)
	start_id = trim(tostring(start_id or ""))
	if start_id == "" then return false, nil end
	local all_nodes = {}
	uci_foreach_c("nodes", function(s)
		if s and s[".name"] then
			all_nodes[s[".name"]] = s
		end
	end)
	if type(draft_override) == "table" then
		local merged = clone(all_nodes[start_id] or {})
		for k, v in pairs(draft_override) do merged[k] = v end
		merged[".name"] = start_id
		all_nodes[start_id] = merged
	end

	local visited = {}
	local in_stack = {}
	local function dfs(nid)
		if not nid or nid == "" or nid == "nil" or nid == "default" then return false, nil end
		if in_stack[nid] then
			return true, nid
		end
		if visited[nid] then
			return false, nil
		end
		visited[nid] = true
		in_stack[nid] = true
		local nd = all_nodes[nid]
		if nd then
			local edges = {}
			if nd.protocol == "_urltest" then
				local children
				if nd.node_add_mode == "batch" then
					children = get_batch_nodes(nd)
				else
					children = nd.urltest_node
					if type(children) == "string" then
						local t = {}
						for w in children:gmatch("%S+") do t[#t + 1] = w end
						children = t
					end
				end
				if type(children) == "table" then
					for _, cid in ipairs(children) do edges[#edges + 1] = cid end
				end
			end
			if tostring(nd.chain_proxy or "") == "1" and nd.preproxy_node then
				edges[#edges + 1] = nd.preproxy_node
			elseif tostring(nd.chain_proxy or "") == "2" and nd.to_node then
				edges[#edges + 1] = nd.to_node
			end
			for _, target in ipairs(edges) do
				local cyc, hit = dfs(trim(tostring(target or "")))
				if cyc then
					in_stack[nid] = nil
					return true, hit
				end
			end
		end
		in_stack[nid] = nil
		return false, nil
	end
	return dfs(start_id)
end

function sync_renamed_sub_group(old_remark, new_remark, cbi_map)
	if not old_remark or old_remark == "" or old_remark == new_remark then return end
	local old_low = old_remark:lower()
	local function rename_encoded(raw)
		if not raw or raw == "" then return nil end
		local gs, changed = "", false
		for g in tostring(raw):gmatch("%S+") do
			if UrlDecode(g):lower() == old_low then
				gs = gs .. " " .. UrlEncode(new_remark)
				changed = true
			else
				gs = gs .. " " .. g
			end
		end
		return changed and trim(gs) or nil
	end
	local foreach_fn = cbi_map and function(st, fn) cbi_map:foreach(st, fn) end or uci_foreach_c
	local get_fn = cbi_map and function(sec, opt) return cbi_map:get(sec, opt) end or uci_get_c
	local set_fn = cbi_map and function(sec, opt, val) cbi_map:set(sec, opt, val) end or uci_set_c
	foreach_fn("nodes", function(e)
		local nid = e[".name"]
		if e.group and e.group:lower() == old_low then
			set_fn(nid, "group", new_remark)
		end
		if e.sub_orig and e.sub_orig ~= "" then
			local ok_o, orig_o = pcall(jsonc.parse, e.sub_orig)
			if ok_o and type(orig_o) == "table" and type(orig_o.group) == "string" and orig_o.group:lower() == old_low then
				orig_o.group = new_remark
				set_fn(nid, "sub_orig", json_stringify(orig_o))
			end
		end
		if e.protocol == "_urltest" and e.node_group then
			local gs = rename_encoded(e.node_group)
			if gs then set_fn(nid, "node_group", gs) end
		end
	end)
	local fo_ng = rename_encoded(get_fn("@global[0]", "failover_node_group"))
	if fo_ng then set_fn("@global[0]", "failover_node_group", fo_ng) end
	foreach_fn("socks", function(sk)
		local s_ng = rename_encoded(sk.backup_node_group)
		if s_ng then set_fn(sk[".name"], "backup_node_group", s_ng) end
	end)
end
