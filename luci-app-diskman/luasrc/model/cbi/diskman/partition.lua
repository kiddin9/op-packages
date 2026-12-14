--[[
LuCI - Lua Configuration Interface
Copyright 2019 lisaac <https://github.com/lisaac/luci-app-diskman>
]]--

require "luci.util"
require("luci.tools.webadmin")
local dm = require "luci.model.diskman"
local dev = arg[1]

if not dm.is_valid_dev_name(dev) then
  luci.http.redirect(luci.dispatcher.build_url("admin/system/diskman"))
  return
end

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

m = SimpleForm("partition", translate("Partition Management"), translate("Partition Disk over LuCI."))
m.template = "diskman/cbi/xsimpleform"
m.redirect = luci.dispatcher.build_url("admin/system/diskman")
m:append(Template("diskman/partition_info"))
m.submit = false
m.reset = false

local disk_info = dm.get_disk_info(dev, true)
local format_cmd = dm.get_format_cmd()

local p_table_str = disk_info.p_table or "UNKNOWN"
local disk_type_str = disk_info.type or ""
local partitions = disk_info.partitions or {}
local whole_disk_mount = dm.get_mount_point(dev)

local is_firmware_partition = dm.is_firmware_partition

local first_partition_start
local disk_has_firmware = false
for _, part in ipairs(partitions) do
  part._raw_mount_point = part.mount_point or "-"
  if is_firmware_partition(part) then
    disk_has_firmware = true
  end
  local start = tonumber(part.sec_start)
  if part.number > 0 and start then
    first_partition_start = math.min(first_partition_start or start, start)
  end
end

local function is_leading_free_space(part)
  -- Protect small unpartitioned bootloader gaps (<= 64 MiB) before the first real partition on boot/eMMC media,
  -- without locking out large deleted first partitions on normal data drives.
  if part.number ~= -1 or not first_partition_start then
    return false
  end
  local sec_end = tonumber(part.sec_end)
  if not sec_end or sec_end >= first_partition_start then
    return false
  end
  if (disk_has_firmware or dev:match("^mmcblk%d+$")) and (tonumber(part.size) or 0) <= 64 * 1024 * 1024 then
    return true
  end
  return false
end

s = m:section(Table, { disk_info }, translate("Device Info"))
s:option(DummyValue, "path", translate("Path"))
s:option(DummyValue, "model", translate("Model"))
s:option(DummyValue, "sn", translate("Serial Number"))
s:option(DummyValue, "size_formated", translate("Size"))
s:option(DummyValue, "sec_size", translate("Sector Size"))

local dv_p_table = s:option(ListValue, "p_table", translate("Partition Table"))
dv_p_table.render = function(self, section, scope)
  local can_edit_pt = not p_table_str:match("Raid")
    and not whole_disk_mount
    and not disk_has_firmware
    and (
      #partitions == 0
      or (#partitions == 1 and partitions[1].number == -1)
      or (p_table_str == "LOOP" and (not partitions[1] or partitions[1]._raw_mount_point == "-"))
    )
  if can_edit_pt then
    self.keylist = {}
    self.vallist = {}
    self:value(p_table_str, p_table_str)
    if p_table_str ~= "GPT" then self:value("GPT", "GPT") end
    if p_table_str ~= "MBR" then self:value("MBR", "MBR") end
    self.default = p_table_str
    ListValue.render(self, section, scope)
  else
    self.template = "cbi/dvalue"
    DummyValue.render(self, section, scope)
  end
end

if disk_type_str:match("md") then
  s:option(DummyValue, "level", translate("Level"))
  s:option(DummyValue, "members_str", translate("Members"))
else
  s:option(DummyValue, "temp", translate("Temp"))
  s:option(DummyValue, "sata_ver", translate("SATA Version"))
  s:option(DummyValue, "rota_rate", translate("Rotation Rate"))
end
s:option(DummyValue, "status", translate("Status"))

local btn_health = s:option(Button, "health", translate("Health"))
btn_health.render = function(self, section, scope)
  if disk_info.health then
    self.inputtitle = disk_info.health
    if disk_info.health == "PASSED" or disk_info.health == "OK" or disk_info.health:match("%%$") then
      self.inputstyle = "add"
    else
      self.inputstyle = "remove"
    end
    Button.render(self, section, scope)
  else
    self.template = "cbi/dvalue"
    DummyValue.render(self, section, scope)
  end
end

local btn_eject = s:option(Button, "_eject")
btn_eject.template = "diskman/cbi/disabled_button"
btn_eject.inputstyle = "remove"
btn_eject.render = function(self, section, scope)
  self.view_disabled = false
  if whole_disk_mount or disk_has_firmware or p_table_str:match("Raid") then
    self.view_disabled = true
  end
  for _, p in ipairs(partitions) do
    if p._raw_mount_point ~= "-" then
      self.view_disabled = true
      break
    end
  end
  if not disk_type_str:match("md") and not nixio.fs.access("/sys/block/" .. dev .. "/device/delete") then
    self.view_disabled = true
  end
  if disk_type_str:match("md") then
    self.inputtitle = translate("Remove")
  else
    self.inputtitle = translate("Eject")
  end
  Button.render(self, section, scope)
end
btn_eject.forcewrite = true
btn_eject.write = function(self, section, value)
  if whole_disk_mount then
    m.errmessage = luci.util.pcdata(string.format(translate("%s is in use! Please unmount it first!"), dev))
    return
  end
  for _, p in ipairs(partitions) do
    if p._raw_mount_point ~= "-" or is_firmware_partition(p) then
      m.errmessage = luci.util.pcdata(string.format(translate("%s is in use! Please unmount it first!"), p.name))
      return
    end
  end
  if disk_type_str:match("md") and dm.command.mdadm then
    luci.util.exec(dm.command.mdadm .. " --stop " .. dm.shellquote("/dev/" .. dev) .. " >/dev/null 2>&1")
    luci.util.exec(dm.command.mdadm .. " --remove " .. dm.shellquote("/dev/" .. dev) .. " >/dev/null 2>&1")
    for _, disk in ipairs(disk_info.members or {}) do
      luci.util.exec(dm.command.mdadm .. " --zero-superblock " .. dm.shellquote(disk) .. " >/dev/null 2>&1")
    end
    dm.gen_mdadm_config()
  elseif nixio.fs.access("/sys/block/" .. dev .. "/device/delete") then
    nixio.fs.writefile("/sys/block/" .. dev .. "/device/delete", "1\n")
  end
  luci.http.redirect(luci.dispatcher.build_url("admin/system/diskman"))
end

-- partitions info
if not p_table_str:match("Raid") then
  s_partition_table = m:section(
    Table,
    partitions,
    translate("Partitions Info"),
    translate("Default 1 MiB alignment, support +size{b,k,m,g,t} or 100% in End Sector")
  )

  s_partition_table:option(DummyValue, "name", translate("Name"))
  s_partition_table:option(DummyValue, "partition_name", translate("Partition Name"))

  local function can_create_in_free_space(part)
    return part
      and part.number == -1
      and not is_leading_free_space(part)
      and (tonumber(part.size) or 0) > 1 * 1024 * 1024
      and p_table_str ~= "UNKNOWN"
      and p_table_str ~= "LOOP"
  end

  local val_sec_start = s_partition_table:option(Value, "sec_start", translate("Start Sector"))
  val_sec_start.render = function(self, section, scope)
    if can_create_in_free_space(partitions[section]) then
      self.template = "cbi/value"
      Value.render(self, section, scope)
    else
      self.template = "cbi/dvalue"
      DummyValue.render(self, section, scope)
    end
  end
  val_sec_start.forcewrite = true
  val_sec_start.write = function(self, section, value)
    partitions[section]._sec_start = value
  end

  local val_sec_end = s_partition_table:option(Value, "sec_end", translate("End Sector"))
  val_sec_end.render = function(self, section, scope)
    if can_create_in_free_space(partitions[section]) then
      self.template = "cbi/value"
      Value.render(self, section, scope)
    else
      self.template = "cbi/dvalue"
      DummyValue.render(self, section, scope)
    end
  end
  val_sec_end.forcewrite = true
  val_sec_end.write = function(self, section, value)
    partitions[section]._sec_end = value
  end

  s_partition_table:option(DummyValue, "size_formated", translate("Size"))
  if p_table_str == "MBR" then
    s_partition_table:option(DummyValue, "type", translate("Type"))
  end
  s_partition_table:option(DummyValue, "used_formated", translate("Used"))
  s_partition_table:option(DummyValue, "free_formated", translate("Free Space"))
  s_partition_table:option(DummyValue, "usage", translate("Usage"))

  local dv_mount_point = s_partition_table:option(DummyValue, "mount_point", translate("Mount Point"))
  dv_mount_point.rawhtml = true
  dv_mount_point.render = function(self, section, scope)
    local raw_mp = partitions[section]._raw_mount_point or "-"
    if raw_mp == "-" then
      partitions[section].mount_point = "-"
    else
      local lines_html = {}
      for line in raw_mp:gmatch("[^\r\n]+") do
        if line == "swap" or line:match("^Raid Member:") then
          lines_html[#lines_html + 1] = luci.util.pcdata(line)
        else
          local short = shorten_mount_path(line)
          lines_html[#lines_html + 1] = string.format(
            '<span title="%s">%s</span>',
            luci.util.pcdata(line),
            luci.util.pcdata(short)
          )
        end
      end
      partitions[section].mount_point = table.concat(lines_html, "<br />")
    end
    DummyValue.render(self, section, scope)
  end

  local sorted_fmts = {}
  for k in pairs(format_cmd) do
    sorted_fmts[#sorted_fmts + 1] = k
  end
  table.sort(sorted_fmts, function(a, b)
    if a == "ext4" then return true end
    if b == "ext4" then return false end
    return a < b
  end)

  local val_fs = s_partition_table:option(Value, "fs", translate("File System"))
  val_fs.forcewrite = true
  val_fs.partitions = partitions
  val_fs.format_cmd = table.concat(sorted_fmts, ",")
  val_fs.write = function(self, section, value)
    partitions[section]._fs = value
  end
  val_fs.render = function(self, section, scope)
    local part = partitions[section]
    if not is_firmware_partition(part)
      and part._raw_mount_point == "-"
      and part.number ~= -1
      and part.type ~= "extended"
      and #sorted_fmts > 0
    then
      self.template = "diskman/cbi/format_button"
      self.inputstyle = "reset"
      self.inputtitle = (part.fs == "raw") and translate("Format") or part.fs
      Button.render(self, section, scope)
    else
      self.template = "cbi/dvalue"
      DummyValue.render(self, section, scope)
    end
  end

  local btn_action = s_partition_table:option(Button, "_action")
  btn_action.forcewrite = true
  btn_action.template = "diskman/cbi/disabled_button"
  btn_action.render = function(self, section, scope)
    local part = partitions[section]
    if is_firmware_partition(part) or is_leading_free_space(part) or p_table_str == "LOOP" then
      self.template = "cbi/dvalue"
      DummyValue.render(self, section, scope)
      return
    end
    self.template = "diskman/cbi/disabled_button"
    if part._raw_mount_point ~= "-"
      or (part.type ~= "extended" and part.number == -1 and ((tonumber(part.size) or 0) <= 1 * 1024 * 1024 or p_table_str == "UNKNOWN"))
    then
      self.view_disabled = true
    elseif part.type == "extended" and type(part.logicals) == "table" and next(part.logicals) ~= nil then
      self.view_disabled = true
    else
      self.view_disabled = false
    end

    if part.number ~= -1 then
      self.inputtitle = translate("Remove")
      self.inputstyle = "remove"
    else
      self.inputtitle = translate("New")
      self.inputstyle = "add"
    end
    Button.render(self, section, scope)
  end

  btn_action.write = function(self, section, value)
    local part = partitions[section]
    if not part or is_firmware_partition(part) or is_leading_free_space(part) then return end

    if value == translate("New") then
      local raw_start = tostring(part._sec_start or part.sec_start or ""):gsub("^%s+", ""):gsub("%s+$", ""):gsub("[sS]$", "")
      local raw_end = tostring(part._sec_end or part.sec_end or ""):gsub("^%s+", ""):gsub("%s+$", "")
      local start_num = tonumber(raw_start)
      local free_start = tonumber(part.sec_start) or 0
      local free_end = tonumber(part.sec_end) or 0
      local logic_sec = tonumber(disk_info.logic_sec) or 512
      local phy_sec = tonumber(disk_info.phy_sec) or logic_sec
      local align = math.max(math.ceil(phy_sec / logic_sec), math.ceil(1048576 / logic_sec))

      if not start_num or start_num < free_start or start_num > free_end then
        m.errmessage = translate("Invalid Start Sector!")
        return
      end

      -- Align start sector to 1 MiB / physical sector boundary
      if start_num < align then
        start_num = align
      elseif (start_num % align) ~= 0 then
        start_num = start_num + (align - (start_num % align))
      end

      local part_type = "primary"
      if p_table_str == "MBR" and disk_info["extended_partition_index"] then
        local ext_part = partitions[disk_info["extended_partition_index"]]
        if ext_part and tonumber(ext_part.sec_start) <= start_num and tonumber(ext_part.sec_end) >= free_end then
          part_type = "logical"
          -- Leave room for EBR metadata before logical partition
          if (start_num - free_start) < align then
            start_num = start_num + align
          end
        end
      end

      local end_num
      local end_size, end_unit = raw_end:match("^%+([%d%.]+)%s*([bkmgtsBKMGTS])i?[bB]?$")
      if raw_end == "100%" then
        end_num = free_end
      elseif tonumber(end_size) and end_unit then
        local unit_map = {
          B = 1,
          S = logic_sec,
          K = 1024,
          M = 1048576,
          G = 1073741824,
          T = 1099511627776
        }
        local mult = unit_map[end_unit:upper()]
        end_num = start_num + math.ceil((tonumber(end_size) * mult) / logic_sec) - 1
        if end_num > free_end and (end_num - free_end) <= align then
          end_num = free_end
        end
      else
        local stripped_end = raw_end:gsub("[sS]$", "")
        end_num = tonumber(stripped_end)
      end

      if not end_num or end_num <= start_num or end_num > free_end then
        m.errmessage = translate("Invalid End Sector!")
        return
      end

      if p_table_str == "GPT" then
        -- Automatically fix backup GPT header if disk was resized/imaged
        luci.util.exec("printf 'Fix\\n' | " .. dm.command.parted .. " ---pretend-input-tty " .. dm.shellquote("/dev/" .. dev) .. " print >/dev/null 2>&1")
      end

      local cmd = string.format(
        "%s -s -a optimal %s mkpart %s %ds %ds",
        dm.command.parted,
        dm.shellquote("/dev/" .. dev),
        part_type,
        start_num,
        end_num
      )
      local rc, out = dm.exec_cmd(cmd)
      dm.reread_partition_table(dev)
      if rc ~= 0 then
        m.errmessage = luci.util.pcdata(out ~= "" and out or "parted mkpart failed")
      else
        luci.http.redirect(luci.dispatcher.build_url("admin/system/diskman/partition/" .. dev))
      end
    elseif value == translate("Remove") then
      local number = tonumber(part.number)
      if not number or number <= 0 then
        m.errmessage = translate("Partition not exists!")
        return
      end
      if part._raw_mount_point ~= "-" then
        m.errmessage = luci.util.pcdata(string.format(translate("%s is in use! Please unmount it first!"), part.name))
        return
      end
      local cmd = string.format("%s -s %s rm %d", dm.command.parted, dm.shellquote("/dev/" .. dev), number)
      local rc, out = dm.exec_cmd(cmd)
      dm.reread_partition_table(dev)
      if rc ~= 0 then
        m.errmessage = luci.util.pcdata(out ~= "" and out or "parted rm failed")
      else
        luci.http.redirect(luci.dispatcher.build_url("admin/system/diskman/partition/" .. dev))
      end
    end
  end
end

return m
