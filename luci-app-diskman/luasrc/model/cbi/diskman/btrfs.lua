--[[
LuCI - Lua Configuration Interface
Copyright 2019 lisaac <https://github.com/lisaac/luci-app-diskman>
]]--

require "luci.util"
require("luci.tools.webadmin")
local nixio = require "nixio"
local dm = require "luci.model.diskman"
local uuid = arg[1]

if not dm.is_valid_uuid(uuid) or not dm.command.btrfs then
  luci.http.redirect(luci.dispatcher.build_url("admin/system/diskman"))
  return
end

local function is_safe_subvol_relpath(p)
  if type(p) ~= "string" or not p:match("^/") or p == "/" then
    return false
  end
  if p:find("/../", 1, true) or p:match("/%.%.$") or p:find("//", 1, true) then
    return false
  end
  return true
end

m = SimpleForm("btrfs", translate("Btrfs"), translate("Manage Btrfs"))
m.template = "diskman/cbi/xsimpleform"
m.redirect = luci.dispatcher.build_url("admin/system/diskman")
m.submit = false
m.reset = false

local btrfs_info = {}
local subvolume_list = {}

local ok_mnt, mnt_err = dm.with_btrfs_mount(uuid, function(mp)
  btrfs_info = dm.get_btrfs_info(mp)
  subvolume_list = dm.get_btrfs_subv(mp)
end)

if not ok_mnt then
  m.errmessage = luci.util.pcdata(mnt_err)
end

-- info
local table_btrfs_info = m:section(Table, { btrfs_info }, translate("Btrfs Info"))
table_btrfs_info:option(DummyValue, "uuid", translate("UUID"))
table_btrfs_info:option(DummyValue, "members", translate("Members"))
table_btrfs_info:option(DummyValue, "data_raid_level", translate("Data"))
table_btrfs_info:option(DummyValue, "metadata_raid_lavel", translate("Metadata"))
table_btrfs_info:option(DummyValue, "size_formated", translate("Size"))
table_btrfs_info:option(DummyValue, "used_formated", translate("Used"))
table_btrfs_info:option(DummyValue, "free_formated", translate("Free Space"))
table_btrfs_info:option(DummyValue, "usage", translate("Usage"))

local v_btrfs_label = table_btrfs_info:option(Value, "label", translate("Label"))
v_btrfs_label.forcewrite = true
local value_btrfs_label = ""
v_btrfs_label.write = function(self, section, value)
  value_btrfs_label = value or ""
end

local btn_update_label = table_btrfs_info:option(Button, "_update_label")
btn_update_label.inputtitle = translate("Update")
btn_update_label.inputstyle = "edit"
btn_update_label.forcewrite = true
btn_update_label.write = function(self, section, value)
  local rc, out
  local ok, err = dm.with_btrfs_mount(uuid, function(mp)
    rc, out = dm.exec_cmd(dm.command.btrfs .. " filesystem label " .. dm.shellquote(mp) .. " " .. dm.shellquote(value_btrfs_label))
  end)
  if not ok or rc ~= 0 then
    m.errmessage = luci.util.pcdata(out or err or "Failed to update label")
    return
  end
  luci.http.redirect(luci.dispatcher.build_url("admin/system/diskman/btrfs/" .. uuid))
end

-- subvolumes (sorted deterministically by ID, followed by creation row)
local ordered_subvolumes = {}
local subv_keys = {}
for k in pairs(subvolume_list) do
  subv_keys[#subv_keys + 1] = k
end
table.sort(subv_keys, function(a, b)
  local na = tonumber(subvolume_list[a].id) or 0
  local nb = tonumber(subvolume_list[b].id) or 0
  return na < nb
end)
for _, k in ipairs(subv_keys) do
  ordered_subvolumes[#ordered_subvolumes + 1] = subvolume_list[k]
end
ordered_subvolumes[#ordered_subvolumes + 1] = { ID = 0 }

table_subvolume = m:section(Table, ordered_subvolumes, translate("SubVolumes"))
table_subvolume:option(DummyValue, "id", translate("ID"))
table_subvolume:option(DummyValue, "top_level", translate("Top Level"))
table_subvolume:option(DummyValue, "uuid", translate("UUID"))
table_subvolume:option(DummyValue, "otime", translate("Otime"))
table_subvolume:option(DummyValue, "snapshots", translate("Snapshots"))

local v_path = table_subvolume:option(Value, "path", translate("Path"))
v_path.forcewrite = true
v_path.render = function(self, section, scope)
  if ordered_subvolumes[section].ID == 0 then
    self.template = "cbi/value"
    self.placeholder = "/my_subvolume"
    self.forcewrite = true
    Value.render(self, section, scope)
  else
    self.template = "cbi/dvalue"
    DummyValue.render(self, section, scope)
  end
end
local value_path
v_path.write = function(self, section, value)
  value_path = value and value:gsub("^%s+", ""):gsub("%s+$", "") or ""
end

local btn_set_default = table_subvolume:option(Button, "_subv_set_default", translate("Default Subvolume"))
btn_set_default.forcewrite = true
btn_set_default.inputstyle = "edit"
btn_set_default.template = "diskman/cbi/disabled_button"
btn_set_default.render = function(self, section, scope)
  local row = ordered_subvolumes[section]
  if row.ID == 0 then
    self.template = "cbi/dvalue"
    DummyValue.render(self, section, scope)
    return
  end
  self.template = "diskman/cbi/disabled_button"
  if row.default_subvolume then
    self.view_disabled = true
    self.inputtitle = translate("Default")
  else
    self.view_disabled = false
    self.inputtitle = translate("Set Default")
  end
  Button.render(self, section, scope)
end
btn_set_default.write = function(self, section, value)
  local row = ordered_subvolumes[section]
  if not row or row.ID == 0 or not row.id then return end
  local subvol_id = tostring(row.id)
  if not subvol_id:match("^%d+$") then return end

  local rc, out
  local ok, err = dm.with_btrfs_mount(uuid, function(mp)
    rc, out = dm.exec_cmd(dm.command.btrfs .. " subvolume set-default " .. subvol_id .. " " .. dm.shellquote(mp))
  end)
  if not ok or rc ~= 0 then
    m.errmessage = luci.util.pcdata(out or err or "Failed to set default subvolume")
  else
    luci.http.redirect(luci.dispatcher.build_url("admin/system/diskman/btrfs/" .. uuid))
  end
end

local btn_remove = table_subvolume:option(Button, "_subv_remove")
btn_remove.template = "diskman/cbi/disabled_button"
btn_remove.forcewrite = true
btn_remove.render = function(self, section, scope)
  local row = ordered_subvolumes[section]
  self.template = "diskman/cbi/disabled_button"
  if row.ID == 0 then
    self.inputtitle = translate("Create")
    self.inputstyle = "add"
    self.view_disabled = false
  elseif row.path == "/" or row.default_subvolume then
    self.inputtitle = translate("Delete")
    self.inputstyle = "remove"
    self.view_disabled = true
  else
    self.inputtitle = translate("Delete")
    self.inputstyle = "remove"
    self.view_disabled = false
  end
  Button.render(self, section, scope)
end
btn_remove.write = function(self, section, value)
  local row = ordered_subvolumes[section]
  if not row then return end
  local rc, out, ok, err

  if value == translate("Delete") then
    if not is_safe_subvol_relpath(row.path) or row.default_subvolume then return end
    ok, err = dm.with_btrfs_mount(uuid, function(mp)
      rc, out = dm.exec_cmd(dm.command.btrfs .. " subvolume delete " .. dm.shellquote(mp .. row.path))
    end)
  elseif value == translate("Create") then
    if not is_safe_subvol_relpath(value_path) then
      m.errmessage = translate("Please input Subvolume Path, Subvolume must start with '/'")
      return
    end
    ok, err = dm.with_btrfs_mount(uuid, function(mp)
      local parent_dir = (mp .. value_path):match("^(.*)/[^/]+$")
      if parent_dir and parent_dir ~= "" then
        nixio.fs.mkdirr(parent_dir)
      end
      rc, out = dm.exec_cmd(dm.command.btrfs .. " subvolume create " .. dm.shellquote(mp .. value_path))
    end)
  else
    return
  end

  if not ok or rc ~= 0 then
    m.errmessage = luci.util.pcdata(out or err or "Subvolume operation failed")
  else
    luci.http.redirect(luci.dispatcher.build_url("admin/system/diskman/btrfs/" .. uuid))
  end
end

-- new snapshot
local s_snapshot = m:section(SimpleSection, translate("New Snapshot"))
local value_source, value_dest, value_readonly

local v_source = s_snapshot:option(Value, "_source", translate("Source Path"), translate("The source path for create the snapshot"))
v_source.placeholder = "/data"
v_source.forcewrite = true
v_source.write = function(self, section, value)
  value_source = value and value:gsub("^%s+", ""):gsub("%s+$", "") or ""
end

local v_readonly = s_snapshot:option(Flag, "_readonly", translate("Readonly"))
v_readonly.forcewrite = true
v_readonly.rmempty = false
v_readonly.disabled = "0"
v_readonly.enabled = "1"
v_readonly.default = "1"
v_readonly.write = function(self, section, value)
  value_readonly = value
end

local v_dest = s_snapshot:option(Value, "_dest", translate("Destination Path (optional)"), translate("The path where you want to store the snapshot"))
v_dest.forcewrite = true
v_dest.placeholder = "/.snapshot/202612150135"
v_dest.write = function(self, section, value)
  value_dest = value and value:gsub("^%s+", ""):gsub("%s+$", "") or ""
end

local btn_snp_create = s_snapshot:option(Button, "_snp_create")
btn_snp_create.title = " "
btn_snp_create.inputtitle = translate("New Snapshot")
btn_snp_create.inputstyle = "add"
btn_snp_create.write = function(self, section, value)
  if not value_source or not value_source:match("^/") or value_source:find("/../", 1, true) or value_source:match("/%.%.$") then
    m.errmessage = translate("Please input Source Path of snapshot, Source Path must start with '/'")
    return
  end

  local dest = value_dest
  if not dest or dest == "" then
    local base = (value_source == "/") and "/root" or value_source
    dest = "/.snapshot" .. base .. "/" .. os.date("%Y%m%d%H%M%S")
  end
  if not is_safe_subvol_relpath(dest) then
    m.errmessage = translate("Please input valid Destination Path starting with '/'")
    return
  end

  local ro_flag = (tostring(value_readonly) == "1") and " -r " or " "
  local rc, out
  local ok, err = dm.with_btrfs_mount(uuid, function(mp)
    local parent_dir = (mp .. dest):match("^(.*)/[^/]+$")
    if parent_dir and parent_dir ~= "" then
      nixio.fs.mkdirr(parent_dir)
    end
    local src_full = (value_source == "/") and mp or (mp .. value_source)
    rc, out = dm.exec_cmd(
      dm.command.btrfs .. " subvolume snapshot" .. ro_flag .. dm.shellquote(src_full) .. " " .. dm.shellquote(mp .. dest)
    )
  end)

  if not ok or rc ~= 0 then
    m.errmessage = luci.util.pcdata(out or err or "Snapshot creation failed")
  else
    luci.http.redirect(luci.dispatcher.build_url("admin/system/diskman/btrfs/" .. uuid))
  end
end

return m
