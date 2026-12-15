# luci-app-log

基于 OpenWrt / Kwrt 原生 `status/logs` 深度重构的增强型日志查看与排障插件，直接接管并替换 **状态 -> 系统日志 (`admin/status/logs`)**，采用标准 LuCI 原生语义组件（`.cbi-section`、`ul.cbi-tabmenu`、`.cbi-button*`、`.cbi-input-*`、`.control-group`、`.alert-message`）与无色相偏向的自适应透明分隔层，**自动跟随当前激活的任意 LuCI 主题（Vantage、Bootstrap、Argon、Material、Aurora 等）呈现一致的原生视觉风格**。

## 核心改进与特性

1. **无缝原位替换 `status/logs`（零文件冲突）与全主题原生自适应**
   - 通过 `root/usr/share/luci/menu.d/zz-luci-app-log.json` 与 `/usr/libexec/luci-app-log-setup` 接管 `admin/status/logs` 并清理旧版二级页签，无需 `--force-overwrite` 即可与 `luci-mod-status` 共存或直接编译进固件。
   - 卡片、页签、按钮、输入框、下拉框与提示横幅全部复用 LuCI 标准语义类名并继承当前主题字体、圆角、边框、阴影与强调色，实现“什么主题就什么风格”。

2. **三合一零刷新数据源切换**
   - **系统日志 (`Syslog`)**：直连 `ubus log.read`（支持 `500 / 1000 / 2000 / 5000 / 全部缓冲`），并在配置了外部日志守护进程或 `log_file` 时自动回退读取。
   - **内核日志 (`Kernel Log / dmesg`)**：修正上游 `dmesg.js` 严重级别掩码与 `<c>` 续行丢失等缺陷；根据 `/proc/uptime` 自动将单调启动秒数换算为**真实时钟时间 + 启动偏移秒数**。
   - **应用与崩溃日志 (`App & Crash Logs`)**：自动发现 `/sys/fs/pstore/*` 内核崩溃转储、持久化 `log_file`、`/tmp/log/*`、`/var/log/*` 及常见插件日志，支持尾部截取读取与一键清空。

3. **面向新手与开发者的交互体验**
   - **一键排障预设**：内置 `警告与错误`、`WAN 与拨号`、`Wi-Fi 与无线`、`DHCP 与 DNS`、`防火墙与 NAT`、`系统与认证`、`存储与 USB` 快捷过滤芯片。
   - **智能排障解析**：点击任意日志行展开详情抽屉，自动识别 15 类高频故障并给出中文排查建议。
   - **实时跟随与调试书签 (`📌 插入书签`)**：轮询刷新自动保护鼠标划词选中文本不丢失；复现故障前一键“插入书签 / 仅看书签后”，精准隔离复现期间产生的新日志。
   - **连续重复折叠 (`×N`)**、**正则/大小写/排除干扰词搜索**、**点击模块胶囊快速只看/Alt+点击排除该进程**、**一键隐私脱敏 (`🛡️ 隐私脱敏`)** 与 **快捷日志设置弹窗**。

## 编译与安装

将 `luci-app-log` 放入 OpenWrt / Kwrt 源码树的 `package/luci-app-log`（或 `feeds/luci/applications/luci-app-log`）：

```sh
make package/luci-app-log/compile V=s
```
