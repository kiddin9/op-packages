# luci-app-log

基于 OpenWrt / Kwrt 原生 `status/logs` 深度重构的增强型日志查看与排障插件，直接接管并替换 **状态 -> 系统日志 (`admin/status/logs`)**。

## 核心改进与特性

1. **原生 LuCI 外层框架 + 美观优先多主题自适应**
   - 外层容器全面采用 LuCI 原生框架类名（`div.cbi-map`、`ul.cbi-tabmenu`、`div.cbi-section` / `div.cbi-section.cbi-tblsection`、`table.table.cbi-section-table`、`button.btn.cbi-button`、`input.cbi-input-text`、`select.cbi-input-select`、`div.cbi-value` 与 `div.alert-message`），自动继承 Vantage、Argon、Bootstrap、Material、Aurora 等任意主题的原生卡片、边框、圆角与按钮质感。
   - 内层保留高颜值交互组件（分色级别徽章、一键排障胶囊芯片栏、严重度 KPI 指标条、正则/大小写内嵌开关、智能排障解析面板与可选独立深色终端视图），并在运行时自动同步主题强调色（`--v-accent` / `--primary-color-high` / `--brand` 等）、深色背景亮度（`html[data-darkmode="true"]` + 背景明度检测）以及零内边距卡片对齐（Argon / Material）。

2. **无缝原位替换 `status/logs`（零文件冲突）**
   - 通过 `root/usr/share/luci/menu.d/zz-luci-app-log.json` 按字典序覆盖 `luci-mod-status.json` 中的 `admin/status/logs`、`admin/status/logs/syslog` 与 `admin/status/logs/dmesg`，无需 `--force-overwrite` 即可与 `luci-mod-status` 共存或直接编译进固件。
   - 若希望在编译固件时顺带剔除 `luci-mod-status` 中冗余的旧版 `syslog.js` / `dmesg.js` / `syslog-wrapper`，可在 `luci-mod-status` 目录应用 `contrib/remove-stock-status-logs.patch`（可选，不打补丁同样直接生效）。

3. **三合一零刷新数据源切换**
   - **系统日志 (`Syslog`)**：直连 `ubus log.read`（支持 `500 / 1000 / 2000 / 5000 / 全部缓冲`，解决上游默认硬编码截断 1000 行的问题），并在配置了外部日志守护进程或 `log_file` 时自动回退读取。
   - **内核日志 (`Kernel Log / dmesg`)**：修正上游 `dmesg.js` 严重级别比较方向反转（`>=` 误写）及 `<14>/<15>` 设施位未掩码、`<c>` 续行丢失等缺陷；根据 `/proc/uptime` 自动将单调启动秒数 `[1234.567890]` 换算为**真实时钟时间 + 启动偏移秒数**。
   - **应用与崩溃日志 (`App & Crash Logs`)**：自动发现 `/sys/fs/pstore/*`（`ramoops` 死机内核崩溃转储，并在页面顶部弹出醒目原生告警横幅）、持久化 `log_file`、`/var/log/*.log` 及常见插件 `/tmp/*.log` 日志，支持尾部截取读取与一键清空。

4. **面向新手与开发者的交互体验**
   - **一键排障预设**：内置 `警告与错误`、`WAN 与拨号`、`Wi-Fi 与无线`、`DHCP 与 DNS`、`防火墙与 NAT`、`系统与认证`、`存储与 USB` 快捷过滤芯片。
   - **智能排障解析**：点击任意日志行展开详情卡片，自动识别 PPPoE PADO 超时/鉴权失败、Wi-Fi 密码或 WPA3/PMF 不兼容、5GHz DFS 雷达静默扫描、dnsmasq 并发耗尽/重绑定拦截、conntrack 表满丢包、内核 OOM 强杀、闪存/文件系统报错等 15 类高频故障并给出中文排查建议。
   - **流式保护与调试打点 (`📌 插入书签`)**：轮询刷新自动保护鼠标划词选中文本不丢失、不乱跳滚动条；复现故障前一键“插入书签 / 仅看书签后”，精准隔离复现期间产生的新日志。
   - **连续重复折叠 (`×N`)**、**正则/大小写/排除干扰词搜索**、**点击模块胶囊快速只看/Alt+点击排除该进程**。
   - **一键隐私脱敏 (`🛡️ 隐私脱敏`)**：开启后在界面展示、复制与“诊断报告”导出时自动脱敏公网 IPv4/IPv6、MAC 后三字节（保留前三位厂商 OUI）及密码/Token 字段，保留内网私有 IP 便于安全发帖求助。
   - **快捷日志设置弹窗**：无需离开当前页即可通过原生 CBI 表单调整 `log_size` 内存缓冲区大小、控制台/Cron 日志级别、持久化路径与远程 Syslog 服务器，或一键重置内存日志缓冲。

## 编译与安装

将 `luci-app-log` 放入 OpenWrt / Kwrt 源码树的 `package/luci-app-log`（或 `feeds/luci/applications/luci-app-log`）：

```sh
make package/luci-app-log/compile V=s
```
