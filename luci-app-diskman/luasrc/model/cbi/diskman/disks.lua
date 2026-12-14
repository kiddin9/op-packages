--[[
LuCI - Lua Configuration Interface
Copyright 2019 lisaac <https://github.com/lisaac/luci-app-diskman>
]]--

require "luci.util"
require("luci.tools.webadmin")
local nixio = require "nixio"
local dm = require "luci.model.diskman"

local function shorten_mount_path(mp)
  if not mp or mp == "" or mp == "-" then return "-" end
  if mp == "/" then return "/" end
  local parts = {}
  for seg in mp:gmatch("[^/]+") do
    if #seg > 14 then
      parts[#parts + 1] = seg:sub(1, 7) .. ".." .. seg:sub(-4)
    else
      parts[#parts + 1] = seg
    end
  end
  return "/" .. table.concat(parts, "/")
end

local function sorted_keys(tbl)
  local keys = {}
  for k in pairs(tbl or {}) do
    keys[#keys + 1] = k
  end
  table.sort(keys)
  return keys
end

-- Use (non-UCI) SimpleForm since we have no related config file
m = SimpleForm("diskman", translate("DiskMan"), translate("Manage Disks over LuCI."))
m.template = "diskman/cbi/xsimpleform"
m:append(Template("diskman/disk_info"))
m.submit = false
m.reset = false

-- rescan disks
rescan = m:section(SimpleSection)
rescan_button = rescan:option(Button, "_rescan")
rescan_button.inputtitle = translate("Rescan Disks")
rescan_button.template = "diskman/cbi/inlinebutton"
rescan_button.inputstyle = "add"
rescan_button.forcewrite = true
rescan_button.write = function(self, section, value)
  luci.util.exec("for h in /sys/class/scsi_host/host*/scan; do [ -w \"$h\" ] && echo '- - -' > \"$h\"; done 2>/dev/null")
  if dm.command.mdadm then
    luci.util.exec(dm.command.mdadm .. " --assemble --scan >/dev/null 2>&1")
  end
  luci.http.redirect(luci.dispatcher.build_url("admin/system/diskman"))
end

-- disks
local disks = dm.list_devices()
local disk_names = sorted_keys(disks)
d = m:section(Table, disks, translate("Disks"))
d.config = "disk"
d:option(DummyValue, "path", translate("Path"))
d:option(DummyValue, "model", translate("Model"))
d:option(DummyValue, "sn", translate("Serial Number"))
d:option(DummyValue, "size_formated", translate("Size"))
d:option(DummyValue, "temp", translate("Temp"))
d:option(DummyValue, "p_table", translate("Partition Table"))
d:option(DummyValue, "sata_ver", translate("SATA Version"))
d:option(DummyValue, "health_status", translate("Health") .. " / " .. translate("Status"))
d.extedit = luci.dispatcher.build_url("admin/system/diskman/partition/%s")

-- raid devices
local raid_devices = {}
if dm.command.mdadm then
  raid_devices = dm.list_raid_devices()
  if next(raid_devices) ~= nil then
    local r = m:section(Table, raid_devices, translate("RAID Devices"))
    r.config = "_raid"
    r:option(DummyValue, "path", translate("Path"))
    r:option(DummyValue, "level", translate("RAID mode"))
    r:option(DummyValue, "size_formated", translate("Size"))
    r:option(DummyValue, "p_table", translate("Partition Table"))
    r:option(DummyValue, "status", translate("Status"))
    r:option(DummyValue, "members_str", translate("Members"))
    r:option(DummyValue, "active", translate("Active"))
    r.extedit = luci.dispatcher.build_url("admin/system/diskman/partition/%s")
  end
end

-- btrfs devices
if dm.command.btrfs then
  local btrfs_devices = dm.list_btrfs_devices()
  if next(btrfs_devices) ~= nil then
    local table_btrfs = m:section(Table, btrfs_devices, translate("Btrfs"))
    table_btrfs:option(DummyValue, "uuid", translate("UUID"))
    table_btrfs:option(DummyValue, "label", translate("Label"))
    table_btrfs:option(DummyValue, "members", translate("Members"))
    table_btrfs:option(DummyValue, "used_formated", translate("Used"))
    table_btrfs.extedit = luci.dispatcher.build_url("admin/system/diskman/btrfs/%s")
  end
end

-- mount point
local mount_point = dm.get_mount_points()
for _, row in ipairs(mount_point) do
  row._raw_mount_point = row.mount_point
  row._raw_mount_options = row.mount_options
end
local _mount_point = {}
table.insert(mount_point, { device = 0 })

local table_mp = m:section(Table, mount_point, translate("Mount Point"))

local v_device = table_mp:option(Value, "device", translate("Device"))
v_device.render = function(self, section, scope)
  if mount_point[section].device == 0 then
    self.template = "cbi/value"
    self.forcewrite = true
    self.keylist = {}
    self.vallist = {}
    for _, dev in ipairs(disk_names) do
      local info = disks[dev]
      if #info.partitions == 0 and not info.inuse then
        self:value(info.path, info.path .. " (" .. info.size_formated .. ")")
      end
      for _, v in ipairs(info.partitions) do
        self:value("/dev/" .. v.name, "/dev/" .. v.name .. " (" .. v.size_formated .. ")")
      end
    end
    for _, md in ipairs(sorted_keys(raid_devices)) do
      local rinfo = raid_devices[md]
      self:value(rinfo.path, rinfo.path .. " (" .. rinfo.size_formated .. ")")
    end
    Value.render(self, section, scope)
  else
    self.template = "cbi/dvalue"
    DummyValue.render(self, section, scope)
  end
end
v_device.write = function(self, section, value)
  _mount_point.device = value and value:gsub("^%s+", ""):gsub("%s+$", "") or ""
end

local v_fs = table_mp:option(Value, "fs", translate("File System"))
v_fs.render = function(self, section, scope)
  if mount_point[section].device == 0 then
    self.template = "cbi/value"
    self.keylist = {}
    self.vallist = {}
    for _, fstype in ipairs({ "auto", "ext4", "exfat", "ntfs3", "vfat", "btrfs", "f2fs" }) do
      self:value(fstype, fstype)
    end
    self.default = "auto"
    self.forcewrite = true
    Value.render(self, section, scope)
  else
    self.template = "cbi/dvalue"
    DummyValue.render(self, section, scope)
  end
end
v_fs.write = function(self, section, value)
  _mount_point.fs = value and value:gsub("%s+", "") or ""
end

local v_mount_option = table_mp:option(Value, "mount_options", translate("Mount Options"))
v_mount_option.render = function(self, section, scope)
  if mount_point[section].device == 0 then
    self.template = "cbi/value"
    self.rawhtml = false
    self.placeholder = "rw,noatime"
    self.forcewrite = true
    Value.render(self, section, scope)
  else
    self.template = "cbi/dvalue"
    local mp_opts = mount_point[section]._raw_mount_options or ""
    local out = {}
    local line_buf = {}
    local length = 0
    for k in mp_opts:gmatch("([^,]+)") do
      local esc = luci.util.pcdata(k)
      if length > 24 and #line_buf > 0 then
        out[#out + 1] = table.concat(line_buf, ",")
        line_buf = { esc }
        length = #k
      else
        line_buf[#line_buf + 1] = esc
        length = length + #k
      end
    end
    if #line_buf > 0 then
      out[#out + 1] = table.concat(line_buf, ",")
    end
    mount_point[section].mount_options = table.concat(out, ",<br />")
    self.rawhtml = true
    DummyValue.render(self, section, scope)
  end
end
v_mount_option.write = function(self, section, value)
  _mount_point.mount_options = value and value:gsub("%s+", "") or ""
end

local v_mount_point = table_mp:option(Value, "mount_point", translate("Mount Point"))
v_mount_point.render = function(self, section, scope)
  if mount_point[section].device == 0 then
    self.template = "cbi/value"
    self.rawhtml = false
    self.placeholder = "/mnt/sda1"
    self.forcewrite = true
    Value.render(self, section, scope)
  else
    self.template = "cbi/dvalue"
    local raw_mp = mount_point[section]._raw_mount_point or ""
    local short_mp = shorten_mount_path(raw_mp)
    mount_point[section].mount_point = string.format(
      '<span title="%s">%s</span>',
      luci.util.pcdata(raw_mp),
      luci.util.pcdata(short_mp)
    )
    self.rawhtml = true
    DummyValue.render(self, section, scope)
  end
end
v_mount_point.write = function(self, section, value)
  _mount_point.mount_point = value and value:gsub("^%s+", ""):gsub("%s+$", "") or ""
end

local btn_umount = table_mp:option(Button, "_mount", translate("Mount"))
btn_umount.forcewrite = true
btn_umount.template = "diskman/cbi/disabled_button"
btn_umount.render = function(self, section, scope)
  if mount_point[section].device == 0 then
    self.inputtitle = translate("Mount")
    self.inputstyle = "add"
    self.view_disabled = false
  else
    self.inputtitle = translate("Umount")
    self.inputstyle = "remove"
    self.view_disabled = dm.is_system_mount_point(mount_point[section]._raw_mount_point)
  end
  Button.render(self, section, scope)
end
btn_umount.write = function(self, section, value)
  local rc, out
  if value == translate("Mount") then
    local dev = _mount_point.device or ""
    local target = _mount_point.mount_point or ""
    if dev == "" or target == "" then
      m.errmessage = translate("Please specify both device and mount point!")
      return
    end
    if not target:match("^/") then
      m.errmessage = translate("Mount point must start with '/'!")
      return
    end
    if not nixio.fs.access(dev) then
      m.errmessage = translate("Device NOT found!")
      return
    end
    nixio.fs.mkdirr(target)
    local fs_arg = (_mount_point.fs and _mount_point.fs ~= "" and _mount_point.fs ~= "auto")
      and (" -t " .. dm.shellquote(_mount_point.fs))
      or ""
    local opt_arg = (_mount_point.mount_options and _mount_point.mount_options ~= "")
      and (" -o " .. dm.shellquote(_mount_point.mount_options))
      or ""
    rc, out = dm.exec_cmd(dm.command.mount .. fs_arg .. opt_arg .. " " .. dm.shellquote(dev) .. " " .. dm.shellquote(target))
  elseif value == translate("Umount") then
    local raw_mp = mount_point[section] and mount_point[section]._raw_mount_point
    if not raw_mp or raw_mp == "" or dm.is_system_mount_point(raw_mp) then
      return
    end
    rc, out = dm.exec_cmd(dm.command.umount .. " " .. dm.shellquote(raw_mp))
  else
    return
  end

  if rc ~= 0 then
    m.errmessage = luci.util.pcdata(out ~= "" and out or "Mount/Umount operation failed")
  else
    luci.http.redirect(luci.dispatcher.build_url("admin/system/diskman"))
  end
end

if dm.command.mdadm or dm.command.btrfs then
  local creation_section = m:section(TypedSection, "_creation")
  creation_section.cfgsections = function()
    return { translate("Creation") }
  end
  if dm.command.mdadm then
    creation_section:tab("raid", translate("RAID"), translate("RAID Creation"))
  end
  if dm.command.btrfs then
    creation_section:tab("btrfs", translate("Btrfs"), translate("Multiple Devices Btrfs Creation"))
  end

  -- raid functions
  if dm.command.mdadm then
    local rname, rmembers, rlevel
    local r_name = creation_section:taboption("raid", Value, "_rname", translate("Raid Name"))
    r_name.placeholder = dm.find_free_md_device() or "/dev/md0"
    r_name.write = function(self, section, value)
      rname = value
    end

    local r_level = creation_section:taboption("raid", ListValue, "_rlevel", translate("Raid Level"))
    local valid_raid = nixio.fs.readfile("/proc/mdstat") or ""
    local pers = valid_raid:match("Personalities%s*:[^\r\n]*") or ""
    if pers:match("%[linear%]") then
      r_level:value("linear", "Linear")
    end
    if pers:match("%[raid0%]") then
      r_level:value("0", "RAID 0")
    end
    if pers:match("%[raid1%]") then
      r_level:value("1", "RAID 1")
    end
    if pers:match("%[raid5%]") then
      r_level:value("5", "RAID 5")
    end
    if pers:match("%[raid6%]") then
      r_level:value("6", "RAID 6")
    end
    if pers:match("%[raid10%]") then
      r_level:value("10", "RAID 10")
    end
    r_level.write = function(self, section, value)
      rlevel = value
    end

    local r_member = creation_section:taboption("raid", DynamicList, "_rmember", translate("Raid Member"))
    for _, dev in ipairs(disk_names) do
      local info = disks[dev]
      if not info.inuse and #info.partitions == 0 then
        r_member:value(info.path, info.path .. " (" .. info.size_formated .. ")")
      end
      for _, v in ipairs(info.partitions) do
        if not v.inuse then
          r_member:value("/dev/" .. v.name, "/dev/" .. v.name .. " (" .. v.size_formated .. ")")
        end
      end
    end
    r_member.write = function(self, section, value)
      rmembers = value
    end

    local r_create = creation_section:taboption("raid", Button, "_rcreate")
    r_create.render = function(self, section, scope)
      self.title = " "
      self.inputtitle = translate("Create Raid")
      self.inputstyle = "add"
      Button.render(self, section, scope)
    end
    r_create.write = function(self, section, value)
      local res = dm.create_raid(rname, rlevel, rmembers)
      if res and res:match("^ERR") then
        m.errmessage = luci.util.pcdata(res)
        return
      end
      dm.gen_mdadm_config()
      luci.http.redirect(luci.dispatcher.build_url("admin/system/diskman"))
    end
  end

  -- btrfs
  if dm.command.btrfs then
    local blabel, bmembers, blevel
    local btrfs_label = creation_section:taboption("btrfs", Value, "_blabel", translate("Btrfs Label"))
    btrfs_label.write = function(self, section, value)
      blabel = value
    end

    local btrfs_level = creation_section:taboption("btrfs", ListValue, "_blevel", translate("Btrfs Raid Level"))
    btrfs_level:value("single", "Single")
    btrfs_level:value("raid0", "RAID 0")
    btrfs_level:value("raid1", "RAID 1")
    btrfs_level:value("raid10", "RAID 10")
    btrfs_level.write = function(self, section, value)
      blevel = value
    end

    local btrfs_member = creation_section:taboption("btrfs", DynamicList, "_bmember", translate("Btrfs Member"))
    for _, dev in ipairs(disk_names) do
      local info = disks[dev]
      if not info.inuse and #info.partitions == 0 then
        btrfs_member:value(info.path, info.path .. " (" .. info.size_formated .. ")")
      end
      for _, v in ipairs(info.partitions) do
        if not v.inuse then
          btrfs_member:value("/dev/" .. v.name, "/dev/" .. v.name .. " (" .. v.size_formated .. ")")
        end
      end
    end
    btrfs_member.write = function(self, section, value)
      bmembers = value
    end

    local btrfs_create = creation_section:taboption("btrfs", Button, "_bcreate")
    btrfs_create.render = function(self, section, scope)
      self.title = " "
      self.inputtitle = translate("Create Btrfs")
      self.inputstyle = "add"
      Button.render(self, section, scope)
    end
    btrfs_create.write = function(self, section, value)
      local res = dm.create_btrfs(blabel, blevel, bmembers)
      if res and res:match("^ERR") then
        m.errmessage = luci.util.pcdata(res)
        return
      end
      luci.http.redirect(luci.dispatcher.build_url("admin/system/diskman"))
    end
  end
end

return m
