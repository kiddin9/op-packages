local api = require "luci.kwall.api"
api.set_default_cbi()

local m = Map(api.appname)
m.pageaction = false
m:appendTemplate("/cbi/workspace_tabs", { ws_domain = "shunt", ws_active = "devices" })
m:appendTemplate("/global/lan_devices")

return api.return_map(m)
