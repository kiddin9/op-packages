local n = require "nixio"
local unpack = table.unpack or unpack
local g = tonumber(arg and arg[1])
if g and g > 0 then
	if not n.setgid(g) then
		io.stderr:write("KWall fatal: nixio.setgid(" .. tostring(g) .. ") failed\n")
		os.exit(1)
	end
end
local target = arg and arg[2]
if not target or target == "" then
	os.exit(2)
end
n.execp(unpack(arg, 2))
io.stderr:write("KWall fatal: nixio.execp(" .. tostring(target) .. ") failed\n")
os.exit(127)
