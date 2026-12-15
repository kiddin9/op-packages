# luci-app-log

基于 OpenWrt / Kwrt 原生 `status/logs` 深度重构的增强型日志查看与排障插件，直接接管并替换 **状态 -> 系统日志 (`admin/status/logs`)**。视觉上契合 Kwrt 默认主题 `luci-theme-vantage` 的技术控制台风格，同时采用 **100% 独立自包含样式隔离（零外部主题 CSS 变量依赖）**，在 Bootstrap、Argon、Material 等任意 LuCI 主题下均保持一致排版。

## 核心改进与特性

1. **无缝原位替换 `status/logs`（零文件冲突）与跨主题独立样式**
   - 通过 `root/usr/share/luci/menu.d/zz-luci-app-log.json` 与 `/usr/libexec/luci-app-log-setup` 接管 `admin/status/logs` 并清理旧版二级页签，彻底消除主题顶部的空白框或重复页签。
   - 样式表完全采用独立的 `--ll-*` 私有色板（冷灰/炭黑层级表面、橄榄绿/荧光青柠信号色）与确定性像素尺寸，不引用任何特定主题的 CSS 变量或样式表，杜绝不同主题根字号（如 `10px / 14px / 16px`）或全局表单规则引起的变形。

2. **三合一零刷新数据源切换**
   - **系统日志 (`Syslog`)**：直连 `ubus log.read`（支持 `500 / 1000 / 2000 / 5000 / 全部缓冲`），并在配置了外部日志守护进程或 `log_file` 时自动回退读取。
   - **内核日志 (`Kernel Log / dmesg`)**：自动探测 `/usr/bin/dmesg` 与 `/bin/dmesg`，修正上游严重级别掩码与 `<c>` 续行解析，将单调启动秒数自动换算为**真实时钟时间 + 启动偏移秒数**。
   - **应用与崩溃日志 (`App & Crash Logs`)**：自动发现 `/sys/fs/pstore/*` 内核崩溃转储、持久化 `log_file`、`/tmp/log/*`、`/var/log/*` 及常见插件（如 PassWall、OpenClash、MosDNS、SmartDNS 等）日志，支持尾部截取读取与一键清空。

3. **面向新手与开发者的交互体验**
   - **一键排障预设**：内置 `警告与错误`、`WAN 与拨号`、`Wi-Fi 与无线`、`DHCP 与 DNS`、`防火墙与 NAT`、`系统与认证`、`存储与 USB` 快捷过滤芯片。
   - **智能排障解析**：点击任意日志行展开详情抽屉，自动识别 15 类高频故障并给出中文排查建议。
   - **实时跟随与调试书签 (`📌 插入书签`)**：轮询刷新自动保护鼠标划词选中文本不丢失；复现故障前一键插入书签分隔线或切换“仅看书签后 (N)”，基于序列号与单调时钟锚点，不受路由器与浏览器时钟偏差影响。
   - **连续重复折叠 (`×N`)**、**正则/大小写/排除干扰词搜索（按 `F` 键快速聚焦）**、**点击模块胶囊快速只看/Alt+点击排除该进程**、**一键隐私脱敏 (`🛡️ 隐私脱敏`)** 与 **快捷日志设置弹窗**。

## 编译与安装

将 `luci-app-log` 放入 OpenWrt / Kwrt 源码树的 `package/luci-app-log`（或 `feeds/luci/applications/luci-app-log`）：

```sh
make package/luci-app-log/compile V=s
```
