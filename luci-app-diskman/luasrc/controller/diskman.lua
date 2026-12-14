--[[
LuCI - Lua Configuration Interface
Copyright 2019 lisaac <https://github.com/lisaac/luci-app-diskman>
]]--

require "luci.util"
local nixio = require "nixio"
module("luci.controller.diskman", package.seeall)

local function has_executable(cmd)
  for _, dir in ipairs({"/usr/sbin", "/sbin", "/usr/bin", "/bin"}) do
    if nixio.fs.access(dir .. "/" .. cmd, "x") then
      return true
    end
  end
  return false
end

local function write_json_response(code, status_text, payload)
  luci.http.status(code, status_text)
  luci.http.prepare_content("application/json")
  luci.http.write_json(payload)
end

function index()
  if not has_executable("parted") then
    return
  end

  local e = entry({"admin", "system", "diskman"}, alias("admin", "system", "diskman", "disks"), _("Disk Man"), 55)
  e.dependent = false
  e.acl_depends = { "luci-app-diskman" }

  entry({"admin", "system", "diskman", "disks"}, form("diskman/disks"), nil).leaf = true
  entry({"admin", "system", "diskman", "partition"}, form("diskman/partition"), nil).leaf = true
  entry({"admin", "system", "diskman", "btrfs"}, form("diskman/btrfs"), nil).leaf = true
  entry({"admin", "system", "diskman", "format_partition"}, call("format_partition"), nil).leaf = true
  entry({"admin", "system", "diskman", "get_disk_info"}, call("get_disk_info"), nil).leaf = true
  entry({"admin", "system", "diskman", "mk_p_table"}, call("mk_p_table"), nil).leaf = true
  entry({"admin", "system", "diskman", "smartdetail"}, call("smart_detail"), nil).leaf = true
  entry({"admin", "system", "diskman", "smartattr"}, call("smart_attr"), nil).leaf = true
end

function format_partition()
  local dm = require "luci.model.diskman"
  local partition_name = luci.http.formvalue("partation_name") or luci.http.formvalue("partition_name")
  local fs = luci.http.formvalue("file_system")

  if not dm.is_valid_dev_name(partition_name) then
    write_json_response(400, "Bad Request", "Partition NOT found!")
    return
  elseif not fs or fs == "" then
    write_json_response(400, "Bad Request", "no file system")
    return
  end

  local code, msg = dm.format_partition(partition_name, fs)
  write_json_response(code, code == 200 and "OK" or "Internal Server Error", msg)
end

function get_disk_info(dev)
  local dm = require "luci.model.diskman"
  if not dm.is_valid_dev_name(dev) then
    write_json_response(400, "Bad Request", "no device")
    return
  end

  local device_info = dm.get_disk_info(dev)
  write_json_response(200, "OK", device_info)
end

function mk_p_table()
  local dm = require "luci.model.diskman"
  local p_table = luci.http.formvalue("p_table")
  local dev = luci.http.formvalue("dev")

  if not dm.is_valid_dev_name(dev) then
    write_json_response(400, "Bad Request", { code = 1, error = "no device" })
    return
  end

  if p_table ~= "GPT" and p_table ~= "MBR" then
    write_json_response(400, "Bad Request", { code = 1, error = "not supported" })
    return
  end

  -- Prevent overwriting partition table when device or any partition is in use
  if dm.get_mount_point(dev) then
    write_json_response(409, "Conflict", { code = 1, error = "Device is currently in use" })
    return
  end
  local info = dm.get_disk_info(dev, true)
  if info and info.partitions then
    for _, p in ipairs(info.partitions) do
      if (p.mount_point and p.mount_point ~= "-") or dm.is_firmware_partition(p) then
        write_json_response(409, "Conflict", { code = 1, error = "Partition is in use or protected" })
        return
      end
    end
  end

  local label = (p_table == "MBR") and "msdos" or "gpt"
  local rc, out = dm.exec_cmd(dm.command.parted .. " -s " .. dm.shellquote("/dev/" .. dev) .. " mktable " .. label)
  dm.reread_partition_table(dev)

  if rc == 0 then
    write_json_response(200, "OK", { code = 0 })
  else
    write_json_response(500, "Internal Server Error", { code = rc, error = out })
  end
end

function smart_detail(dev)
  local dm = require "luci.model.diskman"
  if not dm.is_valid_dev_name(dev) then
    luci.http.redirect(luci.dispatcher.build_url("admin/system/diskman"))
    return
  end
  luci.template.render("diskman/smart_detail", { dev = dev })
end

function smart_attr(dev)
  local dm = require "luci.model.diskman"
  if not dm.is_valid_dev_name(dev) then
    write_json_response(400, "Bad Request", {})
    return
  end

  local attr = dm.get_smart_attributes(dev)
  write_json_response(200, "OK", attr)
end