--[[
LuCI - Lua Configuration Interface
Copyright 2019 lisaac <https://github.com/lisaac/luci-app-diskman>
]]--

require "luci.util"
local nixio = require "nixio"

local CMD = {
  "parted", "mdadm", "blkid", "smartctl", "df",
  "btrfs", "lsblk", "udevadm", "partprobe", "blockdev"
}

local SEARCH_DIRS = { "/usr/sbin", "/sbin", "/usr/bin", "/bin" }
local SYSFS_SECTOR_SIZE = 512
local BTRFS_TMP_MNT = "/tmp/.diskman_btrfs_mnt"
local LEGACY_BTRFS_TMP_MNT = "/tmp/.btrfs_tmp"

local d = { command = {} }

local function trim(s)
  if type(s) ~= "string" then return "" end
  return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function find_bin(cmd)
  for _, dir in ipairs(SEARCH_DIRS) do
    local p = dir .. "/" .. cmd
    if nixio.fs.access(p, "x") then
      return p
    end
  end
  local res = trim(luci.util.exec("/usr/bin/which " .. cmd .. " 2>/dev/null") or "")
  if res ~= "" and nixio.fs.access(res, "x") then
    return res
  end
  return nil
end

for _, cmd in ipairs(CMD) do
  d.command[cmd] = find_bin(cmd)
end

d.command.mount = find_bin("mount") or "/bin/mount"
d.command.umount = find_bin("umount") or "/bin/umount"

local function shellquote(val)
  return "'" .. tostring(val or ""):gsub("'", "'\\''") .. "'"
end
d.shellquote = shellquote

local function exec_cmd(cmd)
  local raw = luci.util.exec("(" .. cmd .. ') 2>&1; printf "\n__DISKMAN_RC__:%d" $?') or ""
  local out, rc_str = raw:match("^(.*)\n__DISKMAN_RC__:(%d+)%s*$")
  if rc_str then
    return tonumber(rc_str) or 1, trim(out)
  end
  local only_rc = raw:match("^__DISKMAN_RC__:(%d+)%s*$")
  if only_rc then
    return tonumber(only_rc) or 1, ""
  end
  return 1, trim(raw)
end
d.exec_cmd = exec_cmd

local function byte_format(byte)
  local val = tonumber(byte) or 0
  if val < 0 then val = 0 end
  local suff = { "B", "KB", "MB", "GB", "TB", "PB" }
  for i = 1, #suff do
    if val >= 1024 and i < #suff then
      val = val / 1024
    else
      return string.format("%.2f %s", val, suff[i])
    end
  end
end
d.byte_format = byte_format

d.is_valid_dev_name = function(dev)
  if type(dev) ~= "string" or not dev:match("^[a-zA-Z0-9_%-]+$") then
    return false
  end
  return nixio.fs.stat("/dev/" .. dev, "type") == "blk"
end

d.is_valid_uuid = function(uuid)
  return type(uuid) == "string" and uuid:match("^[0-9a-fA-F%-]+$") ~= nil
end

d.reread_partition_table = function(dev)
  if not d.is_valid_dev_name(dev) then return end
  if d.command.partprobe then
    luci.util.exec(d.command.partprobe .. " " .. shellquote("/dev/" .. dev) .. " >/dev/null 2>&1")
  elseif d.command.blockdev then
    luci.util.exec(d.command.blockdev .. " --rereadpt " .. shellquote("/dev/" .. dev) .. " >/dev/null 2>&1")
  end
end

local function decode_proc_mount_str(s)
  if not s then return "" end
  return (s:gsub("\\(%d%d%d)", function(oct)
    local n = tonumber(oct, 8)
    return n and string.char(n) or ("\\" .. oct)
  end))
end

local function resolve_dev_path(dev)
  if not dev or not dev:match("^/dev/") then return dev end
  if nixio.fs.realpath then
    local rp = nixio.fs.realpath(dev)
    if rp and rp:match("^/dev/") then
      return rp
    end
  end
  return dev
end

local function is_internal_temp_mount(mp)
  return mp == BTRFS_TMP_MNT or mp == LEGACY_BTRFS_TMP_MNT
end

d.is_system_mount_point = function(mp)
  if not mp then return false end
  return mp == "/" or mp == "/rom" or mp == "/overlay"
    or mp == "/boot" or mp == "/boot/efi"
    or mp == "/dev" or mp == "/proc" or mp == "/sys" or mp == "/tmp"
end

d.is_firmware_partition = function(part)
  if type(part) ~= "table" then return false end
  local mp_str = part.mount_point or "-"
  if mp_str ~= "-" then
    for mp in mp_str:gmatch("[^\r\n]+") do
      if d.is_system_mount_point(trim(mp)) then
        return true
      end
    end
  end
  if part.fs == "squashfs" then
    return true
  end
  local name = (part.partition_name or ""):lower()
  return name:match("^0:") ~= nil
    or name:find("rootfs", 1, true) ~= nil
    or name == "kernel"
    or name == "uboot"
    or name == "u-boot"
    or name == "u-boot-env"
    or name == "bl2"
    or name == "fip"
    or name == "factory"
    or name == "art"
    or name == "recovery"
end

local function read_proc_mounts()
  local entries = {}
  local content = nixio.fs.readfile("/proc/mounts") or ""
  for line in content:gmatch("[^\r\n]+") do
    local dev, mp, fs, opts, dump, pass = line:match("^(%S+)%s+(%S+)%s+(%S+)%s+(%S+)%s+(%S+)%s+(%S+)")
    if dev and dev:match("^/dev/") then
      local decoded_mp = decode_proc_mount_str(mp)
      if not is_internal_temp_mount(decoded_mp) then
        entries[#entries + 1] = {
          device = dev,
          real_device = resolve_dev_path(dev),
          mount_point = decoded_mp,
          fs = fs,
          mount_options = opts,
          dump = dump,
          pass = pass
        }
      end
    end
  end
  return entries
end

local function is_raid_member(partition)
  if not partition or partition == "" or partition == "-" then return nil end
  local mdstat = nixio.fs.readfile("/proc/mdstat")
  if not mdstat then return nil end
  for line in mdstat:gmatch("[^\r\n]+") do
    local md, rest = line:match("^(md%d+)%s*:%s*(.+)")
    if md and rest then
      for token in rest:gmatch("%S+") do
        local mdev = token:match("^([^%[%s%(]+)%[%d+%]")
        if mdev == partition then
          return "Raid Member: " .. md
        end
      end
    end
  end
  return nil
end
d.is_raid_member = is_raid_member

local function get_mount_point(partition, mounts_cache)
  if not partition or partition == "" or partition == "-" then return nil end
  local target = "/dev/" .. partition
  local entries = mounts_cache or read_proc_mounts()
  local mps = {}
  local seen = {}
  for _, e in ipairs(entries) do
    if (e.device == target or e.real_device == target) and not seen[e.mount_point] then
      seen[e.mount_point] = true
      mps[#mps + 1] = e.mount_point
    end
  end
  if #mps > 0 then
    return table.concat(mps, "\n")
  end

  local swaps = nixio.fs.readfile("/proc/swaps") or ""
  for line in swaps:gmatch("[^\r\n]+") do
    local sdev = line:match("^(%S+)%s+")
    if sdev and sdev:match("^/dev/") then
      if sdev == target or resolve_dev_path(sdev) == target then
        return "swap"
      end
    end
  end

  return is_raid_member(partition)
end
d.get_mount_point = get_mount_point

local function get_df_map()
  local map = {}
  if not d.command.df then return map end
  local out = luci.util.exec(d.command.df .. " -kP 2>/dev/null") or ""
  for line in out:gmatch("[^\r\n]+") do
    local dev, blocks, used, avail, pct = line:match("^(%S+)%s+(%d+)%s+(%d+)%s+(%d+)%s+(%d+)%%")
    if dev and dev:match("^/dev/") then
      local item = {
        used = (tonumber(used) or 0) * 1024,
        free = (tonumber(avail) or 0) * 1024,
        usage = pct .. "%"
      }
      map[dev] = item
      local rp = resolve_dev_path(dev)
      if rp and not map[rp] then
        map[rp] = item
      end
    end
  end
  return map
end

local function get_partition_usage(partition, df_map)
  if not partition or partition == "-" or not nixio.fs.access("/dev/" .. partition) then
    return 0, 0, "-"
  end
  local map = df_map or get_df_map()
  local item = map["/dev/" .. partition]
  if not item then
    return 0, 0, "-"
  end
  return item.used, item.free, item.usage
end

local function read_sysfs_str(path)
  local val = trim(nixio.fs.readfile(path) or "")
  return val ~= "" and val or nil
end

local function get_emmc_health(device)
  if not device:match("^mmcblk%d+$") then return nil end
  local path = "/sys/class/block/" .. device .. "/device/"
  if not nixio.fs.access(path) then return nil end
  local dev_type = read_sysfs_str(path .. "type")
  local translate = require("luci.i18n").translate
  local info = {}
  if dev_type then
    info.sata_ver = dev_type
  end
  local sn = read_sysfs_str(path .. "serial")
  if sn then
    info.sn = sn
  end
  local lifetime
  for value in (nixio.fs.readfile(path .. "life_time") or ""):gmatch("%S+") do
    local estimate = tonumber(value)
    if estimate and estimate >= 1 and estimate <= 11 then
      lifetime = math.max(lifetime or 0, estimate)
    end
  end
  if lifetime then
    if lifetime == 11 then
      info.health = translate("Estimated lifetime exceeded")
    else
      info.health = string.format("%d-%d%%", 100 - lifetime * 10, 110 - lifetime * 10)
    end
  end
  local eol = tonumber(nixio.fs.readfile(path .. "pre_eol_info") or "")
  if eol == 1 then
    info.status = translate("Normal")
  elseif eol == 2 then
    info.status = translate("Warning")
  elseif eol == 3 then
    info.status = translate("Urgent")
  end
  if info.health or info.status or info.sn or info.sata_ver then
    return info
  end
  return nil
end

d.get_emmc_attributes = function(device)
  local attrs = {}
  if not device or not device:match("^mmcblk%d+$") then return attrs end
  local path = "/sys/class/block/" .. device .. "/device/"
  if not nixio.fs.access(path) then return attrs end
  local translate = require("luci.i18n").translate

  local function add(k, v)
    if v and v ~= "" then
      attrs[#attrs + 1] = { key = k, value = v }
    end
  end

  add(translate("Type"), read_sysfs_str(path .. "type"))
  add(translate("Model"), read_sysfs_str(path .. "name"))
  add(translate("Serial Number"), read_sysfs_str(path .. "serial"))
  add(translate("Manufacturer ID"), read_sysfs_str(path .. "manfid"))
  add(translate("OEM ID"), read_sysfs_str(path .. "oemid"))
  add(translate("Hardware Revision"), read_sysfs_str(path .. "hwrev"))
  add(translate("Firmware Revision"), read_sysfs_str(path .. "fwrev"))
  add(translate("Manufacturing Date"), read_sysfs_str(path .. "date"))

  local lt = read_sysfs_str(path .. "life_time")
  if lt then
    local a, b = lt:match("^(%S+)%s*(%S*)")
    local function fmt_lt(v)
      local n = tonumber(v)
      if not n or n == 0 then return v end
      if n == 11 then return string.format("0x%02X (%s)", n, translate("Estimated lifetime exceeded")) end
      if n >= 1 and n <= 10 then
        return string.format("0x%02X (%d%% - %d%%)", n, (n - 1) * 10, n * 10)
      end
      return v
    end
    if a and a ~= "" then add(translate("Life Time Estimation A (SLC)"), fmt_lt(a)) end
    if b and b ~= "" then add(translate("Life Time Estimation B (MLC/TLC)"), fmt_lt(b)) end
  end

  local eol = tonumber(read_sysfs_str(path .. "pre_eol_info") or "")
  if eol then
    local map = {
      [1] = "0x01 (" .. translate("Normal") .. ")",
      [2] = "0x02 (" .. translate("Warning") .. ")",
      [3] = "0x03 (" .. translate("Urgent") .. ")"
    }
    add(translate("Pre-EOL Info"), map[eol] or tostring(eol))
  end

  return attrs
end

local function get_smart_info(device)
  local emmc_info = get_emmc_health(device)
  if emmc_info then return emmc_info end

  local smart_info = {}
  local sys_dev_dir = "/sys/class/block/" .. device .. "/device/"
  local sys_sn = read_sysfs_str(sys_dev_dir .. "serial")
  if sys_sn then smart_info.sn = sys_sn end

  if not d.command.smartctl or device:match("^md%d+$") or device:match("^vd[a-z]+$") then
    local st = read_sysfs_str(sys_dev_dir .. "state")
    if st then
      smart_info.status = (st == "live" or st == "running") and "ACTIVE" or st:upper()
    end
    return smart_info
  end

  local section = 0
  local is_nvme_or_kv = false
  local lines = luci.util.execl(d.command.smartctl .. " -H -A -i -n standby -f brief " .. shellquote("/dev/" .. device) .. " 2>/dev/null") or {}

  for _, line in ipairs(lines) do
    if line:match("NVMe Log") or line:match("^NVMe Version:") or line:match("^Total NVM Capacity:") then
      is_nvme_or_kv = true
    end

    local start_sec = line:match("^=== START OF (.*) SECTION ===")
    if start_sec then
      if start_sec:match("INFORMATION") then
        section = 1
      elseif start_sec:match("SMART DATA") then
        section = 2
      else
        section = 0
      end
    else
      if not smart_info.status then
        local pmode = line:match("^Device is in (%S+) mode")
        if pmode then smart_info.status = pmode end
      end

      if not smart_info.health then
        local h = line:match("overall%-health.-:%s*(%S+)") or line:match("^SMART Health Status:%s*(.+)")
        if h then smart_info.health = trim(h) end
      end

      local attrib, val
      if section == 1 then
        attrib, val = line:match("^(.-):%s+(.+)")
      elseif section == 2 then
        local ata_id, ata_raw = line:match("^%s*(%d+)%s+%S+%s+[0x%xPOSRCK%-]+%s+[%d%-]+%s+[%d%-]+%s+[%d%-]+%s+%S+%s+(.+)")
        if not ata_id then
          -- standard 10-column ATA table fallback
          ata_id, ata_raw = line:match("^%s*(%d+)%s+%S+%s+0x%x+%s+%d+%s+%d+%s+[%d%-]+%s+%S+%s+%S+%s+%S+%s+(.+)")
        end
        if ata_id then
          attrib, val = ata_id, trim(ata_raw)
        elseif is_nvme_or_kv or line:match("^(.-):%s+(.+)") then
          attrib, val = line:match("^(.-):%s+(.+)")
        end
      end

      if attrib and val then
        attrib = trim(attrib)
        val = trim(val)
        if attrib == "Power mode is" or attrib == "Power mode was" then
          smart_info.status = val:match("(%S+)")
        elseif attrib == "Serial Number" or attrib == "Serial number" then
          smart_info.sn = val
        elseif attrib == "194" or attrib == "190" or attrib == "Temperature" or attrib == "Current Drive Temperature" then
          if val ~= "-" then
            local deg = val:match("^(%d+)") or val:match("(%d+)%s*C")
            if deg and (attrib ~= "190" or not smart_info.temp) then
              smart_info.temp = deg .. "°C"
            end
          end
        elseif attrib == "Rotation Rate" then
          smart_info.rota_rate = val
        elseif attrib == "SATA Version is" then
          smart_info.sata_ver = val
        elseif attrib == "NVMe Version" then
          smart_info.nvme_ver = val
        end
      end
    end
  end

  if not smart_info.sata_ver then
    if smart_info.nvme_ver then
      smart_info.sata_ver = "NVMe " .. smart_info.nvme_ver
    elseif is_nvme_or_kv or device:match("^nvme") then
      smart_info.sata_ver = "NVMe"
    end
  end

  if not smart_info.status then
    local st = read_sysfs_str(sys_dev_dir .. "state")
    if st then
      smart_info.status = (st == "live" or st == "running") and "ACTIVE" or st:upper()
    elseif smart_info.health then
      smart_info.status = "ACTIVE"
    end
  end

  return smart_info
end

d.get_smart_attributes = function(dev)
  if not d.is_valid_dev_name(dev) then return {} end
  if dev:match("^mmcblk%d+$") then
    return d.get_emmc_attributes(dev)
  end
  if not d.command.smartctl then return {} end

  local content = luci.util.exec(d.command.smartctl .. " -H -A -i " .. shellquote("/dev/" .. dev) .. " 2>/dev/null") or ""
  if content == "" then return {} end

  local ata_attrs = {}
  local kv_attrs = {}
  local in_info_or_data = false

  for ln in content:gmatch("[^\r\n]+") do
    if ln:match("^=== START OF .* SECTION ===") then
      in_info_or_data = true
    else
      local id, name, flag, value, worst, thresh, atype, updated, raw =
        ln:match("^%s*(%d+)%s+(%S+)%s+(0x%x+)%s+(%d+)%s+(%d+)%s+([%d%-]+)%s+(%S+)%s+(%S+)%s+%S+%s+(.+)$")
      if id and tonumber(id) then
        ata_attrs[#ata_attrs + 1] = {
          id = string.format("%02X", tonumber(id)),
          attrbute = name,
          attribute = name,
          flag = flag,
          value = value,
          worst = worst,
          thresh = thresh,
          type = atype,
          updated = updated,
          raw = trim(raw)
        }
      elseif in_info_or_data then
        local k, v = ln:match("^(.-):%s+(.+)$")
        if k and v then
          k = trim(k)
          v = trim(v)
          if k ~= "" and not k:match("^smartctl") and not k:match("^Copyright") and not k:match("^Local Time is") then
            kv_attrs[#kv_attrs + 1] = { key = k, value = v }
          end
        end
      end
    end
  end

  if #ata_attrs > 0 then
    return ata_attrs
  end
  return kv_attrs
end

local function parse_parted_info(keys, line)
  local result = {}
  local values = {}
  for value in line:gmatch("(.-)[:;]") do
    values[#values + 1] = value
  end
  for i = 1, #keys do
    result[keys[i]] = values[i] or ""
  end
  return result
end

local function detect_partition_fs(part_name)
  if not part_name or part_name == "-" or not nixio.fs.access("/dev/" .. part_name) then
    return ""
  end
  if d.command.lsblk then
    local fs = trim(luci.util.exec(d.command.lsblk .. " -no fstype " .. shellquote("/dev/" .. part_name) .. " 2>/dev/null") or "")
    fs = fs:match("(%S+)") or ""
    if fs ~= "" then return fs end
  end
  if d.command.blkid then
    local fs = trim(luci.util.exec(d.command.blkid .. " -s TYPE -o value " .. shellquote("/dev/" .. part_name) .. " 2>/dev/null") or "")
    fs = fs:match("(%S+)") or ""
    if fs ~= "" then return fs end
  end
  return ""
end

local function get_sysfs_disk_fallback(device)
  local sys_block = "/sys/class/block/" .. device
  local sectors = tonumber(read_sysfs_str(sys_block .. "/size") or "0") or 0
  local logic_sec = tonumber(read_sysfs_str(sys_block .. "/queue/logical_block_size") or "512") or 512
  local phy_sec = tonumber(read_sysfs_str(sys_block .. "/queue/physical_block_size") or tostring(logic_sec)) or logic_sec
  local model = read_sysfs_str(sys_block .. "/device/model")
    or read_sysfs_str(sys_block .. "/device/name")
    or (device:match("^vd") and "VirtIO Disk" or "-")
  return {
    path = "/dev/" .. device,
    size = tostring(sectors * SYSFS_SECTOR_SIZE),
    type = device:match("^md") and "md" or "disk",
    logic_sec = tostring(logic_sec),
    phy_sec = tostring(phy_sec),
    p_table = "UNKNOWN",
    model = model,
    flags = "",
    partitions = {}
  }
end

local function get_parted_info(device)
  if not device then return nil end
  local DEVICE_INFO_KEYS = { "path", "size", "type", "logic_sec", "phy_sec", "p_table", "model", "flags" }
  local PARTITION_INFO_KEYS = { "number", "sec_start", "sec_end", "size", "fs", "tag_name", "flags" }
  local partitions_temp = {}
  local disk_temp
  local mounts_cache = read_proc_mounts()
  local df_map = get_df_map()

  if d.command.parted then
    local lines = luci.util.execl(d.command.parted .. " -s -m " .. shellquote("/dev/" .. device) .. " unit s print free 2>/dev/null") or {}
    for _, line in ipairs(lines) do
      if line:sub(1, #("/dev/" .. device .. ":")) == ("/dev/" .. device .. ":") then
        disk_temp = parse_parted_info(DEVICE_INFO_KEYS, line)
        disk_temp.partitions = {}
        local logic_sec = tonumber(disk_temp["logic_sec"]) or 512
        if disk_temp["size"] then
          local length = tonumber((disk_temp["size"]:gsub("^(%d+)s$", "%1"))) or 0
          disk_temp["size"] = tostring(length * logic_sec)
        end
        if not disk_temp["model"] or trim(disk_temp["model"]) == "" then
          disk_temp["model"] = get_sysfs_disk_fallback(device).model
        end
        if disk_temp["p_table"] == "msdos" then
          disk_temp["p_table"] = "MBR"
        elseif disk_temp["p_table"] and disk_temp["p_table"] ~= "" then
          disk_temp["p_table"] = disk_temp["p_table"]:upper()
        else
          disk_temp["p_table"] = "UNKNOWN"
        end
      elseif disk_temp and line:match("^%d+:") then
        local partition_temp = parse_parted_info(PARTITION_INFO_KEYS, line)
        local logic_sec = tonumber(disk_temp["logic_sec"]) or 512
        if partition_temp["size"] then
          local length = tonumber((partition_temp["size"]:gsub("^(%d+)s$", "%1"))) or 0
          local newsize = length * logic_sec
          partition_temp["size"] = newsize
          partition_temp["size_formated"] = byte_format(newsize)
        else
          partition_temp["size"] = 0
          partition_temp["size_formated"] = byte_format(0)
        end

        partition_temp["number"] = tonumber(partition_temp["number"]) or -1
        if partition_temp["fs"] == "free" then
          partition_temp["number"] = -1
          partition_temp["fs"] = "Free Space"
          partition_temp["name"] = "-"
        elseif disk_temp["p_table"] == "LOOP" then
          partition_temp["name"] = device
        elseif device:match("%d$") then
          partition_temp["name"] = device .. "p" .. partition_temp["number"]
        else
          partition_temp["name"] = device .. partition_temp["number"]
        end

        local uevent = (partition_temp["name"] and partition_temp["name"] ~= "-")
          and nixio.fs.readfile("/sys/class/block/" .. partition_temp["name"] .. "/uevent")
          or ""
        partition_temp["partition_name"] = (uevent or ""):match("\nPARTNAME=([^\r\n]+)")
          or (uevent or ""):match("^PARTNAME=([^\r\n]+)")
          or "-"

        if partition_temp["number"] > 0 and (partition_temp["fs"] == "" or not partition_temp["fs"]) then
          partition_temp["fs"] = detect_partition_fs(partition_temp["name"])
        end
        partition_temp["fs"] = (partition_temp["fs"] == "" or not partition_temp["fs"]) and "raw" or partition_temp["fs"]
        partition_temp["sec_start"] = partition_temp["sec_start"] and partition_temp["sec_start"]:gsub("s$", "") or "0"
        partition_temp["sec_end"] = partition_temp["sec_end"] and partition_temp["sec_end"]:gsub("s$", "") or "0"

        local mp = (partition_temp["name"] and partition_temp["name"] ~= "-")
          and get_mount_point(partition_temp["name"], mounts_cache)
          or nil
        partition_temp["mount_point"] = mp or "-"

        if partition_temp["mount_point"] ~= "-" then
          partition_temp["used"], partition_temp["free"], partition_temp["usage"] =
            get_partition_usage(partition_temp["name"], df_map)
          partition_temp["used_formated"] = byte_format(partition_temp["used"])
          partition_temp["free_formated"] = byte_format(partition_temp["free"])
        else
          partition_temp["used"], partition_temp["free"], partition_temp["usage"] = 0, 0, "-"
          partition_temp["used_formated"] = "-"
          partition_temp["free_formated"] = "-"
        end

        partitions_temp[#partitions_temp + 1] = partition_temp
      end
    end
  end

  if not disk_temp then
    disk_temp = get_sysfs_disk_fallback(device)
  end

  if disk_temp["p_table"] == "MBR" then
    for i, p in ipairs(partitions_temp) do
      if disk_temp["extended_partition_index"] and p["number"] > 4 then
        local ext_p = partitions_temp[disk_temp["extended_partition_index"]]
        if ext_p and tonumber(p["sec_end"]) <= tonumber(ext_p["sec_end"]) and tonumber(p["sec_start"]) >= tonumber(ext_p["sec_start"]) then
          p["type"] = "logical"
          table.insert(ext_p["logicals"], i)
        end
      elseif p["number"] <= 4 and p["number"] > 0 then
        local s = nixio.fs.readfile("/sys/block/" .. device .. "/" .. p["name"] .. "/size")
        if s then
          local real_size_sec = (tonumber(s) or 0) * SYSFS_SECTOR_SIZE
          if real_size_sec ~= p["size"] then
            disk_temp["extended_partition_index"] = i
            p["type"] = "extended"
            p["size"] = real_size_sec
            p["size_formated"] = byte_format(real_size_sec)
            p["fs"] = "-"
            p["logicals"] = {}
          else
            p["type"] = "primary"
          end
        else
          p["type"] = "primary"
        end
      end
    end
  end

  disk_temp.partitions = partitions_temp
  return disk_temp
end

local function mddetail(mdpath)
  local detail = {}
  local path = mdpath and mdpath:match("^/dev/md%d+$")
  if path and d.command.mdadm then
    local lines = luci.util.execl(d.command.mdadm .. " --detail " .. shellquote(path) .. " 2>/dev/null") or {}
    for _, line in ipairs(lines) do
      local key, value = line:match("^%s*(.-)%s*:%s*(.-)%s*$")
      if key and key ~= "" and value ~= "" then
        detail[key] = value
      end
    end
  end
  return detail
end

d.get_mount_points = function()
  local res = {}
  for _, e in ipairs(read_proc_mounts()) do
    res[#res + 1] = {
      device = e.device,
      mount_point = e.mount_point,
      fs = e.fs,
      mount_options = e.mount_options,
      dump = e.dump,
      pass = e.pass
    }
  end
  return res
end

d.get_disk_info = function(device, wakeup)
  if not device then return nil end
  local smart_info = get_smart_info(device)
  local raid_p_table = is_raid_member(device)
  local was_standby = (smart_info.status == "STANDBY")
  local disk_info

  if not was_standby or wakeup or device:match("^md%d+$") then
    disk_info = get_parted_info(device)
    disk_info["sec_size"] = tostring(disk_info["logic_sec"] or "-") .. "/" .. tostring(disk_info["phy_sec"] or "-")
    disk_info["size_formated"] = byte_format(tonumber(disk_info["size"]) or 0)
    if was_standby then
      smart_info = get_smart_info(device)
    end
  else
    disk_info = get_sysfs_disk_fallback(device)
    disk_info["sec_size"] = tostring(disk_info["logic_sec"] or "-") .. "/" .. tostring(disk_info["phy_sec"] or "-")
    disk_info["size_formated"] = byte_format(tonumber(disk_info["size"]) or 0)
    disk_info["p_table"] = "-"
  end

  for k, v in pairs(smart_info) do
    disk_info[k] = v
  end

  if raid_p_table then
    disk_info["p_table"] = raid_p_table
  end

  disk_info["p_table"] = disk_info["p_table"] or "UNKNOWN"
  disk_info["type"] = disk_info["type"] or (device:match("^md") and "md" or "disk")
  disk_info["partitions"] = disk_info["partitions"] or {}

  if device:match("^md%d+$") or disk_info.type:match("md") then
    local raid_info = d.list_raid_devices()[device]
    if raid_info then
      for k, v in pairs(raid_info) do
        disk_info[k] = v
      end
      disk_info["type"] = "md"
    end
  end

  return disk_info
end

d.list_raid_devices = function()
  local raid_devices = {}
  local mdstat = nixio.fs.readfile("/proc/mdstat")
  if not mdstat then return raid_devices end

  for line in mdstat:gmatch("[^\r\n]+") do
    local mdpath, list = line:match("^(md%d+)%s*:%s*(.+)")
    if mdpath and list then
      local tokens = {}
      for tok in list:gmatch("%S+") do
        tokens[#tokens + 1] = tok
      end
      local active = table.remove(tokens, 1) or "inactive"
      local level = "-"
      if active == "active" and tokens[1] and not tokens[1]:match("%[%d+%]") then
        level = table.remove(tokens, 1)
      elseif tokens[1] and tokens[1]:match("^%(auto%-read%-only%)$") then
        table.remove(tokens, 1)
      end

      local members = {}
      for _, member in ipairs(tokens) do
        local member_path = member:match("^([^%[%s%(]+)%[%d+%]")
        if member_path then
          members[#members + 1] = "/dev/" .. member_path
        else
          members[#members + 1] = member
        end
      end

      local size = tonumber(read_sysfs_str(string.format("/sys/class/block/%s/size", mdpath)) or "0") or 0
      local detail = mddetail("/dev/" .. mdpath)
      local state = detail["State"] and detail["State"]:upper() or active:upper()

      raid_devices[mdpath] = {
        path = "/dev/" .. mdpath,
        size = size * SYSFS_SECTOR_SIZE,
        size_formated = byte_format(size * SYSFS_SECTOR_SIZE),
        active = active:upper(),
        level = level,
        members = members,
        members_str = table.concat(members, ", "),
        status = state
      }
    end
  end

  return raid_devices
end

d.list_devices = function()
  local target_devnames = {}
  local dev_iter = nixio.fs.dir("/dev")
  if dev_iter then
    for dev in dev_iter do
      if dev:match("^sd[a-z]+$")
        or dev:match("^mmcblk%d+$")
        or dev:match("^sata[a-z0-9]+$")
        or dev:match("^nvme%d+n%d+$")
        or dev:match("^vd[a-z]+$")
      then
        if nixio.fs.access("/sys/class/block/" .. dev) and not nixio.fs.access("/sys/class/block/" .. dev .. "/partition") then
          target_devnames[#target_devnames + 1] = dev
        end
      end
    end
  end
  table.sort(target_devnames)

  local mounts_cache = read_proc_mounts()
  local devices = {}

  for _, bname in ipairs(target_devnames) do
    local device_info = {}
    local device = "/dev/" .. bname
    local size = tonumber(read_sysfs_str(string.format("/sys/class/block/%s/size", bname)) or "0") or 0
    local model = read_sysfs_str(string.format("/sys/class/block/%s/device/model", bname))
      or read_sysfs_str(string.format("/sys/class/block/%s/device/name", bname))
      or (bname:match("^vd") and "VirtIO Disk" or nil)

    local partitions = {}
    local part_glob = nixio.fs.glob("/sys/block/" .. bname .. "/" .. bname .. "*")
    if part_glob then
      for part in part_glob do
        if nixio.fs.access(part .. "/partition") then
          local pname = nixio.fs.basename(part)
          local pnum = tonumber(read_sysfs_str(part .. "/partition") or "0") or 0
          local psectors = tonumber(read_sysfs_str(part .. "/size") or "0") or 0
          local psize = byte_format(psectors * SYSFS_SECTOR_SIZE)
          local mp = get_mount_point(pname, mounts_cache)
          if mp then device_info["inuse"] = true end
          partitions[#partitions + 1] = {
            name = pname,
            number = pnum,
            size_formated = psize,
            inuse = mp
          }
        end
      end
    end
    table.sort(partitions, function(a, b)
      if a.number ~= b.number then return a.number < b.number end
      return a.name < b.name
    end)

    device_info["path"] = device
    device_info["size_formated"] = byte_format(size * SYSFS_SECTOR_SIZE)
    device_info["model"] = model or "-"
    device_info["partitions"] = partitions
    device_info["inuse"] = device_info["inuse"] or get_mount_point(bname, mounts_cache)

    if d.command.udevadm then
      local udevinfo = {}
      local lines = luci.util.execl(d.command.udevadm .. " info --query=property --name=" .. shellquote(device) .. " 2>/dev/null") or {}
      for _, attr in ipairs(lines) do
        local k, v = attr:match("^([^=]+)=(.*)$")
        if k then udevinfo[trim(k)] = trim(v) end
      end
      device_info["info"] = udevinfo
      if udevinfo["ID_MODEL"] and udevinfo["ID_MODEL"] ~= "" then
        device_info["model"] = (udevinfo["ID_MODEL"]:gsub("_", " "))
      end
    end

    devices[bname] = device_info
  end

  return devices
end

d.get_format_cmd = function()
  local AVAILABLE_FMTS = {
    ext2 = { cmd = "mkfs.ext2", option = "-F -E lazy_itable_init=1" },
    ext3 = { cmd = "mkfs.ext3", option = "-F -E lazy_itable_init=1" },
    ext4 = { cmd = "mkfs.ext4", option = "-F -E lazy_itable_init=1" },
    fat32 = { cmd = "mkfs.fat", alt_cmd = "mkfs.vfat", option = "-F 32" },
    exfat = { cmd = "mkfs.exfat", option = "" },
    f2fs = { cmd = "mkfs.f2fs", option = "-f" },
    hfsplus = { cmd = "mkhfs", option = "-f" },
    ntfs = { cmd = "mkfs.ntfs", option = "-f" },
    swap = { cmd = "mkswap", option = "-f" },
    btrfs = { cmd = "mkfs.btrfs", option = "-f" }
  }
  local result = {}
  for fmt, obj in pairs(AVAILABLE_FMTS) do
    local bin = find_bin(obj.cmd) or (obj.alt_cmd and find_bin(obj.alt_cmd))
    if bin then
      result[fmt] = { cmd = bin, option = obj.option }
    end
  end
  return result
end

d.find_free_md_device = function()
  for num = 0, 127 do
    local p = "/dev/md" .. tostring(num)
    if not nixio.fs.access(p) then
      return p
    end
  end
  return nil
end

d.create_raid = function(rname, rlevel, rmembers)
  if not d.command.mdadm then
    return "ERR: mdadm not available"
  end
  if type(rmembers) ~= "table" then
    return "ERR: Not enough members"
  end

  local valid_levels = { linear = true, ["0"] = true, ["1"] = true, ["5"] = true, ["6"] = true, ["10"] = true }
  if not rlevel or not valid_levels[tostring(rlevel)] then
    return "ERR: Invalid raid level"
  end

  local seen = {}
  local members = {}
  for _, v in ipairs(rmembers) do
    local dev_path = trim(tostring(v or ""))
    local short = dev_path:match("^/dev/([a-zA-Z0-9_%-]+)$")
    if not short or not d.is_valid_dev_name(short) then
      return "ERR: Invalid member device: " .. dev_path
    end
    if not seen[dev_path] then
      seen[dev_path] = true
      members[#members + 1] = shellquote(dev_path)
    end
  end

  local target_md
  local clean_name = trim(tostring(rname or ""))
  if clean_name == "" then
    target_md = d.find_free_md_device()
    if not target_md then return "ERR: Cannot find free md device" end
  elseif clean_name:match("^md%d+$") then
    target_md = "/dev/" .. clean_name
  elseif clean_name:match("^/dev/md%d+$") then
    target_md = clean_name
  elseif clean_name:match("^/dev/md/[a-zA-Z0-9_%-]+$") then
    target_md = clean_name
  elseif clean_name:match("^[a-zA-Z0-9_%-]+$") then
    target_md = "/dev/md/" .. clean_name
  else
    return "ERR: Invalid raid name"
  end

  if (rlevel == "5" or rlevel == "6") and #members < 3 then
    return "ERR: Not enough members (RAID 5/6 requires at least 3)"
  elseif rlevel == "10" and #members < 4 then
    return "ERR: Not enough members (RAID 10 requires at least 4)"
  elseif #members < 2 then
    return "ERR: Not enough members (requires at least 2)"
  end

  nixio.fs.mkdirr("/dev/md")
  local cmd = string.format(
    "%s --create %s --run --assume-clean --homehost=any --level=%s --raid-devices=%d %s",
    d.command.mdadm,
    shellquote(target_md),
    shellquote(rlevel),
    #members,
    table.concat(members, " ")
  )
  local rc, out = exec_cmd(cmd)
  if rc ~= 0 then
    return "ERR: " .. (out ~= "" and out or "mdadm failed")
  end
  return out
end

d.gen_mdadm_config = function()
  if not d.command.mdadm or not nixio.fs.access("/etc/config/mdadm") then return end
  local uci = require "luci.model.uci"
  local x = uci.cursor()
  x:foreach("mdadm", "array", function(s) x:delete("mdadm", s[".name"]) end)

  for _, v in ipairs(luci.util.execl(d.command.mdadm .. " -D -s 2>/dev/null") or {}) do
    local device, uuid = v:match("^ARRAY%s+(%S+).+UUID=(%S+)")
    if device and uuid then
      local section_name = x:add("mdadm", "array")
      x:set("mdadm", section_name, "device", device)
      x:set("mdadm", section_name, "uuid", uuid)
    end
  end
  x:commit("mdadm")
  if nixio.fs.access("/etc/init.d/mdadm", "x") then
    luci.util.exec("/etc/init.d/mdadm enable >/dev/null 2>&1")
  end
end

d.list_btrfs_devices = function()
  local btrfs_device = {}
  if not d.command.btrfs then return btrfs_device end
  local current_uuid
  local lines = luci.util.execl(d.command.btrfs .. " filesystem show -d --raw 2>/dev/null") or {}
  for _, line in ipairs(lines) do
    local raw_label, uuid = line:match("^Label:%s+(.-)%s+uuid:%s+(%S+)")
    if raw_label and uuid then
      current_uuid = uuid
      local clean_label = raw_label:match("^'(.*)'$") or raw_label
      btrfs_device[current_uuid] = { label = clean_label, uuid = uuid }
    elseif current_uuid and btrfs_device[current_uuid] then
      local used = line:match("Total devices.+used%s+(%d+)")
      if used then
        btrfs_device[current_uuid]["used"] = tonumber(used)
        btrfs_device[current_uuid]["used_formated"] = byte_format(tonumber(used))
      end
      local size, device = line:match("devid.+size%s+(%d+).+path%s+(%S+)%s*$")
      if size and device then
        local nsize = tonumber(size) or 0
        btrfs_device[current_uuid]["size"] = (btrfs_device[current_uuid]["size"] or 0) + nsize
        btrfs_device[current_uuid]["size_formated"] = byte_format(btrfs_device[current_uuid]["size"])
        btrfs_device[current_uuid]["members"] = btrfs_device[current_uuid]["members"]
          and (btrfs_device[current_uuid]["members"] .. ", " .. device)
          or device
      end
    end
  end
  return btrfs_device
end

d.create_btrfs = function(blabel, blevel, bmembers)
  local mkfs_btrfs = find_bin("mkfs.btrfs")
  if not d.command.btrfs or not mkfs_btrfs or type(bmembers) ~= "table" or next(bmembers) == nil then
    return "ERR: No btrfs support or no members selected"
  end

  local valid_levels = { single = true, dup = true, raid0 = true, raid1 = true, raid1c3 = true, raid1c4 = true, raid5 = true, raid6 = true, raid10 = true }
  if not blevel or not valid_levels[blevel] then
    return "ERR: Invalid Btrfs RAID level"
  end

  local seen = {}
  local members = {}
  for _, v in ipairs(bmembers) do
    local dev_path = trim(tostring(v or ""))
    local short = dev_path:match("^/dev/([a-zA-Z0-9_%-]+)$")
    if not short or not d.is_valid_dev_name(short) then
      return "ERR: Invalid member device: " .. dev_path
    end
    if not seen[dev_path] then
      seen[dev_path] = true
      members[#members + 1] = shellquote(dev_path)
    end
  end

  if (blevel == "raid0" or blevel == "raid1") and #members < 2 then
    return "ERR: Btrfs " .. blevel .. " requires at least 2 members"
  elseif blevel == "raid10" and #members < 4 then
    return "ERR: Btrfs raid10 requires at least 4 members"
  end

  local label_arg = ""
  local clean_label = trim(tostring(blabel or ""))
  if clean_label ~= "" then
    label_arg = " -L " .. shellquote(clean_label)
  end

  local cmd = mkfs_btrfs .. " -f" .. label_arg .. " -d " .. shellquote(blevel) .. " " .. table.concat(members, " ")
  local rc, out = exec_cmd(cmd)
  if rc ~= 0 then
    return "ERR: " .. (out ~= "" and out or "mkfs.btrfs failed")
  end
  return out
end

d.with_btrfs_mount = function(uuid, fn)
  if not d.is_valid_uuid(uuid) or not d.command.btrfs then
    return false, "Invalid Btrfs UUID"
  end
  -- Clean up any leftover legacy mount from older diskman versions
  if nixio.fs.access(LEGACY_BTRFS_TMP_MNT) then
    luci.util.exec(d.command.umount .. " " .. shellquote(LEGACY_BTRFS_TMP_MNT) .. " >/dev/null 2>&1")
    nixio.fs.remover(LEGACY_BTRFS_TMP_MNT)
  end

  nixio.fs.mkdirr(BTRFS_TMP_MNT)
  luci.util.exec(d.command.umount .. " " .. shellquote(BTRFS_TMP_MNT) .. " >/dev/null 2>&1")

  local rc, out = exec_cmd(
    d.command.mount .. " -t btrfs -o subvol=/ " .. shellquote("UUID=" .. uuid) .. " " .. shellquote(BTRFS_TMP_MNT)
  )
  if rc ~= 0 then
    nixio.fs.remover(BTRFS_TMP_MNT)
    return false, out ~= "" and out or "Failed to mount Btrfs root subvolume"
  end

  local ok, res1, res2 = pcall(fn, BTRFS_TMP_MNT)
  luci.util.exec(d.command.umount .. " " .. shellquote(BTRFS_TMP_MNT) .. " >/dev/null 2>&1")
  nixio.fs.remover(BTRFS_TMP_MNT)

  if not ok then
    return false, tostring(res1)
  end
  return true, res1, res2
end

d.get_btrfs_info = function(m_point)
  local btrfs_info = {}
  if not m_point or not d.command.btrfs then return btrfs_info end
  local uuid, raw_label, members
  local show_lines = luci.util.execl(d.command.btrfs .. " filesystem show --raw " .. shellquote(m_point) .. " 2>/dev/null") or {}
  for _, line in ipairs(show_lines) do
    if not uuid and not raw_label then
      raw_label, uuid = line:match("^Label:%s+(.-)%s+uuid:%s+(%S+)")
    else
      local mb = line:match("%s+devid.+path%s+(%S+)")
      if mb then
        members = members and (members .. ", " .. mb) or mb
      end
    end
  end

  if not raw_label or not uuid then return btrfs_info end
  local label = raw_label:match("^'(.*)'$")
  if label == nil then
    label = (raw_label == "none") and "" or raw_label
  end

  local used, free, data_raid_level, metadata_raid_lavel
  local usage_lines = luci.util.execl(d.command.btrfs .. " filesystem usage -b " .. shellquote(m_point) .. " 2>/dev/null") or {}
  for _, line in ipairs(usage_lines) do
    if not used then
      used = line:match("^%s+Used:%s+(%d+)")
    end
    if not free then
      free = line:match("^%s+Free %(estimated%):%s+(%d+)")
    end
    if not data_raid_level then
      data_raid_level = line:match("^Data,%s*(%w+)")
    end
    if not metadata_raid_lavel then
      metadata_raid_lavel = line:match("^Metadata,%s*(%w+)")
    end
    local mixed = line:match("^Data%+Metadata,%s*(%w+)")
    if mixed then
      data_raid_level = data_raid_level or mixed
      metadata_raid_lavel = metadata_raid_lavel or mixed
    end
  end

  if used and free then
    local n_used = tonumber(used) or 0
    local n_free = tonumber(free) or 0
    local total = n_used + n_free
    local pct = total > 0 and string.format("%.2f%%", (n_used / total) * 100) or "0.00%"
    btrfs_info = {
      uuid = uuid,
      label = label,
      data_raid_level = data_raid_level or "-",
      metadata_raid_lavel = metadata_raid_lavel or "-",
      used = n_used,
      free = n_free,
      size = total,
      size_formated = byte_format(total),
      used_formated = byte_format(n_used),
      free_formated = byte_format(n_free),
      members = members or "-",
      usage = pct
    }
  end
  return btrfs_info
end

d.get_btrfs_subv = function(m_point, snapshot)
  local subvolume = {}
  if not m_point or not d.command.btrfs then return subvolume end

  local res = luci.util.exec(d.command.btrfs .. " subvolume get-default " .. shellquote(m_point) .. " 2>/dev/null") or ""
  local default_subvolume_id = res:match("^ID%s+(%S+)")

  if not snapshot then
    local section_snap, _uuid, _otime, _id, _snap
    local show_root = luci.util.execl(d.command.btrfs .. " subvolume show " .. shellquote(m_point) .. " 2>/dev/null") or {}
    for _, line in ipairs(show_root) do
      if not section_snap then
        if not _uuid then
          _uuid = line:match("^%s*UUID:%s+(%S+)")
        elseif not _otime then
          _otime = trim(line:match("^%s+Creation time:%s+(.+)") or "")
          if _otime == "" then _otime = nil end
        elseif not _id then
          _id = line:match("^%s+Subvolume ID:%s+(%S+)")
        elseif line:match("^%s+Snapshot%(s%):") then
          section_snap = true
        end
      else
        local snap_item = trim(line)
        if snap_item ~= "" then
          _snap = _snap and (_snap .. ", /" .. snap_item) or ("/" .. snap_item)
        end
      end
    end
    if _id then
      subvolume["0" .. _id] = {
        id = _id,
        top_level = "-",
        uuid = _uuid or "-",
        otime = _otime or "-",
        snapshots = _snap or "-",
        path = "/"
      }
      if default_subvolume_id == _id then
        subvolume["0" .. _id].default_subvolume = 1
      end
    end
  end

  local list_cmd = d.command.btrfs .. " subvolume list -gcu" .. (snapshot and "s " or " ") .. shellquote(m_point) .. " 2>/dev/null"
  for _, line in ipairs(luci.util.execl(list_cmd) or {}) do
    local id, gen, top_level, uuid, path, otime, otime2
    if snapshot then
      id, gen, top_level, otime, otime2, uuid, path =
        line:match("^ID%s+(%S+)%s+gen%s+(%S+)%s+cgen.-top level%s+(%S+)%s+otime%s+(%S+)%s+(%S+)%s+uuid%s+(%S+)%s+path%s+(.-)%s*$")
    else
      id, gen, top_level, uuid, path =
        line:match("^ID%s+(%S+)%s+gen%s+(%S+)%s+cgen.-top level%s+(%S+)%s+uuid%s+(%S+)%s+path%s+(.-)%s*$")
    end
    if id and gen and top_level and uuid and path then
      subvolume[id] = {
        id = id,
        gen = gen,
        top_level = top_level,
        otime = trim((otime or "") .. " " .. (otime2 or "")),
        uuid = uuid,
        snapshots = "-",
        path = "/" .. path
      }
      if not snapshot then
        local show_sub = luci.util.execl(d.command.btrfs .. " subvolume show " .. shellquote(m_point .. "/" .. path) .. " 2>/dev/null") or {}
        local section_snap = false
        local snaps
        for _, line_show in ipairs(show_sub) do
          if not section_snap then
            local create_time = line_show:match("^%s+Creation time:%s+(.+)")
            if create_time then
              subvolume[id]["otime"] = trim(create_time)
            elseif line_show:match("^%s+Snapshot%(s%):") then
              section_snap = true
            end
          else
            local snap_item = trim(line_show)
            if snap_item ~= "" then
              snaps = snaps and (snaps .. ", /" .. snap_item) or ("/" .. snap_item)
            end
          end
        end
        if snaps then subvolume[id]["snapshots"] = snaps end
      end
      if subvolume[id]["otime"] == "" then
        subvolume[id]["otime"] = "-"
      end
    end
  end

  if default_subvolume_id and subvolume[default_subvolume_id] then
    subvolume[default_subvolume_id].default_subvolume = 1
  end

  return subvolume
end

d.format_partition = function(partition, fs)
  if not d.is_valid_dev_name(partition) then
    return 400, "Partition NOT found!"
  end
  if get_mount_point(partition) then
    return 409, "Partition is in use! Please unmount it first!"
  end

  local uevent = nixio.fs.readfile("/sys/class/block/" .. partition .. "/uevent") or ""
  local part_name = uevent:match("\nPARTNAME=([^\r\n]+)") or uevent:match("^PARTNAME=([^\r\n]+)") or "-"
  local cur_fs = detect_partition_fs(partition)
  if d.is_firmware_partition({ partition_name = part_name, fs = cur_fs, mount_point = "-" }) then
    return 403, "Protected firmware partition cannot be formatted!"
  end

  local format_cmd = d.get_format_cmd()
  if not format_cmd[fs] then
    return 400, "Filesystem NOT supported!"
  end

  local opt = (format_cmd[fs].option and format_cmd[fs].option ~= "") and (" " .. format_cmd[fs].option) or ""
  local cmd = format_cmd[fs].cmd .. opt .. " " .. shellquote("/dev/" .. partition)
  local rc, out = exec_cmd(cmd)
  if rc ~= 0 then
    return 500, (out ~= "" and out or "Format command failed")
  end
  return 200, "OK"
end

return d
