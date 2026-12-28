local _M = {}

-- 本地核心与运行组件元数据（统一交由 OpenWrt opkg / apk 软件包管理器与固件源维护）
_M.order = {
	"kwall",
	"sing-box",
	"chinadns-ng",
}

_M.kwall = {
	name = "KWall",
	pkg_manager = true,
	pkg_name = "luci-app-kwall",
	is_self_pkg = true,
	no_bin_path = true,
}

_M["sing-box"] = {
	name = "Sing-Box",
	cmd_version = "version",
	default_path = "/usr/bin/sing-box",
	pkg_manager = true,
	pkg_name = "sing-box",
}

_M["chinadns-ng"] = {
	name = "ChinaDNS-NG",
	cmd_version = "-V | awk '{print $2}'",
	default_path = "/usr/bin/chinadns-ng",
	pkg_manager = true,
	pkg_name = "chinadns-ng",
	no_bin_path = true,
}

return _M
