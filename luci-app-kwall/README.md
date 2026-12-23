# KWall (`luci-app-kwall`)

面向现代 OpenWrt 22.03+ / Kwrt（纯 `fw4 / nftables` 单一原子防火墙栈，纯 `Sing-Box (sing-box-extended >= 1.14.0)` 单核全协议架构）深度重构与轻量化演进的高性能透明代理客户端及服务端 LuCI 应用（`v1.0-1`）。

> **项目渊源与独立维护声明**：本项目基于 [Openwrt-Passwall/openwrt-passwall](https://github.com/Openwrt-Passwall/openwrt-passwall "null")（`GPL-3.0`）二次开发，由 **kiddin9（Kwrt / [openwrt.ai](https://openwrt.ai "null")）** 独立维护，与 PassWall 官方项目无隶属关系；相关问题与建议请仅在本仓库或 Kwrt 社区反馈。

## 与上游项目的隔离边界与架构取舍

为彻底消除衍生包与上游包之间的文件覆盖、配置污染及内核网络栈冲突，KWall 从软件包层到 Linux 内核数据面均采用 **100% 独立命名空间**，不包含任何读取、修改或迁移 `passwall` 配置的逻辑，甚至可在同一固件内互不干扰地并存：

| 隔离维度 | KWall (`luci-app-kwall`) 独立命名空间 | 说明 | 
| ----- | ----- | ----- | 
| **软件包与语言包** | `luci-app-kwall` / `luci-i18n-kwall-zh-cn` | 独立软件包名、菜单路由（`admin/services/kwall`）与 `rpcd` ACL | 
| **UCI 与数据目录** | `/etc/config/kwall`、`kwall_server`、`/etc/kwall/*`、`/usr/share/kwall/*` | 独立配置、规则缓存、本地自动快照与运行目录（`/tmp/etc/kwall*`） | 
| **LuCI 模块与静态资源** | `luci.kwall.*`、`/luci-static/resources/view/kwall/*`、`/luci-static/kwall/*` | 懒加载模块化 Controller 与带版本指纹的浏览器缓存静态资源 | 
| **防火墙表 / 集合 / 链** | `nftables` `inet kwall` 表、`kwl_*` 集合、`KWL_*` 链、`/var/etc/kwall.include` | 纯 `fw4` 原生原子加载，零 `iptables / ipset` 依赖 | 
| **内核路由表 / 标记 / 组** | TProxy `table 998`、TUN `kwl-tun` (`table 106`)、`0x4b005731` / `0x4b005732`、`DIRECT_GID=9922` | 独立 `fwmark`（`KWL1` / `KWL2`）、策略路由优先级与进程直连豁免组 | 
| **本地默认协同端口** | 外置 DNS 协同 `1253`、透明重定向起点 `2041`、本地监听 / API 起点 `2070` / `2078` / `2090` / `29090` | 全部错开常见代理默认端口，并支持运行时端口冲突自动顺延探测 | 

在此基础上，KWall 围绕现代 OpenWrt / Kwrt 路由器做出了四项核心架构演进：

1. **纯 `fw4 / nftables` 单一防火墙数据面**：彻底移除 `fw3 / iptables / ipset` 双栈历史代码，依托单一 `inet kwall` 表与动态 `nftset` 实现大陆网段内核直通、双向 `ct mark` 旁路 `fw4` Flowtable 硬件卸载（直连跑满硬件加速、代理稳走内核栈）及 IPv6 / WebRTC 防泄漏护栏。

2. **`O(1)` 内核级设备访问控制 + 简洁分流双向联动**：移除拉起多个核心实例、消耗大量内存的传统多实例设备 ACL（约 1,500 行），统一收敛至 `nftables` 集合级 **设备访问控制**（全屋接管 + 黑名单内核零穿透直通 / 白名单代理模式 / 游戏联机高端口豁免保 NAT1），`<30ms` 零重启热生效，并与单核简洁分流按设备指定出站双向打通。

3. **纯 `Sing-Box 1.14+ (sing-box-extended)` 单核全协议架构**：基于 `sing-box-extended` 单一核心原生支持 `XHTTP (SplitHTTP / XMUX / 上下行 CDN 分离)`、`mKCP`、`VLESS Encryption`、`REALITY X25519MLKEM768`、`Rmux` 以及 `AnyTLS / TUIC / Hysteria2 / MASQUE / ShadowTLS`，同时保持对标准版 `sing-box` 的向下兼容；简洁分流采用 Sing-Box 1.14 原生 `evaluate + match_response` 响应级国内 IP 兜底，`luci-app-kwall` 自身与 `Sing-Box` 核心更新均直接联动 OpenWrt `opkg / apk` 软件包管理器。

4. **按需懒加载 Controller 与前端静态缓存架构**：将原本逾 7,300 行的单体 Controller 拆分为轻量路由入口与 6 个按需懒加载子模块（菜单构建与状态心跳 Lua 解析开销降低 75%～95%）；将节点选择器与分享链接编解码器抽离为浏览器强缓存静态 JS/CSS，外层 100% 采用原生 LuCI 容器类名自适应 `vantage`、`bootstrap`、`argon`、`material` 等亮 / 暗色主题。

## 工作区导航与交互设计

顶栏收敛为 **5 大核心工作区**（加按需显隐的 **服务端**），全站严格保持 **「顶栏工作区 + 单排子标签」两级扁平导航**，无多层标签嵌套与冗余顶层标题：

| 顶栏工作区 | 单层子标签 | 核心能力与交互亮点 | 
| ----- | ----- | ----- | 
| **总览与基本设置** | `基本设置` / `智能优选` | 双行运行状态看板（国内 / 海外懒加载连通测速、按需 **七平台流媒体与 AI 解锁及延迟探测**、真实落地 IP / 国旗 / ASN 识别、带宽限保护的 `KW-*` 结构化故障自愈提示、一键启停与 **⚡ 节点快捷切换** 抽屉）；简洁分流启用时自动将底层端口与回退 DNS 折叠为单行拓扑摘要；境内出海 / 海外回国双场景切换；智能优选监控看板 | 
| **节点与订阅** | `订阅与概览` / `节点列表` / `偏好与过滤` | **订阅概览与管理二合一卡片**（解析 `Subscription-Userinfo` 响应头字节级色阶流量进度条、到期预警、**`Clash.Meta -> v2rayN -> KWall` 多级 UA 自动降级协商**、订阅专属私有 DNS 隔离与跳过节点回执）；**万能导入**（自动识别订阅 URL、`clash://` / `sing-box://` / `mihomo://` / `sub://` 协议解包、含 `proxy-providers` 的 Clash YAML、Sing-Box JSON 与文件拖拽）；36 地区多关键字检索、连接指纹 **安全去重（自动重绑引用）**、表头三态排序、浮动批处理条与 **侧滑快速编辑抽屉（内置免重启单节点 / 链式代理隔离实测）** | 
| **分流与设备** | `分流规则` / `设备访问控制` / `分流参数` / `自定义规则列表` / `规则库与更新` | `nftables` `O(1)` **设备访问控制**（全屋接管黑名单直通 / 白名单代理 / 高端口直通豁免 / 绑定简洁分流出口，`<30ms` 热生效）；支持按局域网设备模拟的 **「试一试」零发包 `<3ms` 双层（内核层 → 分流层）静态推演高亮**；侧滑规则编辑抽屉（内置规则集检索多选、在线设备一键点选与内核直通冲突自动联动、异构节点混选）；远程 **Clash Rule-Set（`.yaml` / `.list` / `.txt`）** 纯 Lua 原生转译；ZeroTier / Tailscale / WireGuard 等异地组网网段未豁免检测与一键直连 | 
| **系统与高级** | `DNS 高级` / `转发配置` / `核心设置` / `Socks 配置` / `系统与维护` / `组件更新` | 打开即达高频 `DNS 高级`；顶部动态推导 **当前 DNS 实际查询路径**（点击步骤直接滚动定位并高亮对应配置）、按域名 DNS 复写（第三方解锁 DNS / 内网 Split-DNS / 静态 Hosts / RCODE）、AdGuardHome / MosDNS 零劫持协同端口；Redirect / TProxy 与混合 / 全局 TUN 引擎；**四大模块勾选备份与局部合并/替换还原**、**5 份本地防呆自动快照**、**两遍语义级脱敏诊断包导出** 与核心组件在线更新 | 
| **连接与诊断** | `实时连接` / `分流诊断` / 四通道实时日志 | 分流通道实时流量占比条 + 精确到具体规则步骤的活跃连接列表（支持点击通道胶囊过滤、一键加入内核直通、**主域名及子域名 / 仅精确域名** 双粒度钉选加规则及一键撤销）；单域名全链路诊断 + **六维并发一键故障定责（含 `SFE / NSS-ECM` 第三方内核加速冲突检测）**；四通道日志支持鼠标框选自动冻结刷新、`全部 / WARN+ / ERROR` 过滤与一键复制 | 
| **服务端** | 按需动态显隐 | 多协议入站服务端与多用户独立分流管理；启用服务端或勾选“在顶栏常驻显示服务端”时显示于顶栏，默认收纳于 `系统与高级 -> 系统与维护` | 

## 核心网络特性与国内宽带专项优化

* **拓扑指纹比对零断流热切**：当主核心为启用 Clash API 的 `Sing-Box 1.14+` 时，除顶栏 **⚡ 快捷切换** 外，常规点击 **`[保存并应用]`** 亦会自动比对底层拓扑指纹（端口、DNS 模式、内核集合与规则集哈希）。仅变更主节点、默认出站或分流规则指向时，自动通过本地 Clash API 毫秒级热切 Selector 并仅清理旧代理连接，**不杀核心、不刷防火墙、不重启 Dnsmasq，国内游戏、会议与下载零断流**。

* **五大零配置静默护栏（无额外冗余开关，随网络拓扑自动生效）**：

  1. **国产 App 私有 HTTPDNS 防绕过**：跟随 `DNS 重定向` 自动在防火墙层对阿里、腾讯、百度、字节等商业私有 HTTPDNS 专用 IP 的 `80/443` 快速返回 `TCP RST / ICMP Unreachable`（排在 `direct_ip` 白名单之后，不误伤 `223.5.5.5` / `1.12.12.12` 等公共 DoH），并在核心 DNS 层拦截 `httpdns.*` 调度域名，促使客户端 `<5ms` 回退标准 DNS 与 FakeIP 管线。

  2. **工业级 `FakeIP Filter` 免污染白名单**：开启 FakeIP 时自动前置各主流操作系统联网探针、主机游戏 STUN / NAT 域名、局域网本地域名、NTP 域名及国内本地回环认证域名，并自动融合用户 `direct_host` 与 `domains_excluded`。

  3. **无 RTC 电池硬路由冷启动裸 IP NTP 抢救**：`UDP 123` 与主流 NTP 域名全程强制直连；开机检测到系统时间未同步时，先通过公共 NTP **裸 IP**（零 DNS 依赖）执行 3 秒硬超时极速校时再拉起核心，根除断电重启后因时间错误导致的 TLS / REALITY / DoH 握手死锁。

  4. **国内双栈宽带海外 `AAAA` 精细剥离**：直连与 FakeIP 白名单域名完整保留原生 `A + AAAA` 双栈解析，跑满国内 IPv6 CDN 与教育网/PT 带宽；同时基于 Sing-Box 1.14+ 原生 `query_type: ["AAAA"]` 规则精准剥离代理域名 IPv6 解析，消除海外失效 IPv6 造成的 Happy Eyeballs 首屏等待卡顿。

  5. **直连加密 DNS 动态公网 `/24` 隐私 ECS**：启动及 PPPoE 重拨时自动提取 WAN 合法公网 IPv4（严格排除 `100.64.0.0/10` CGNAT 与私网地址）并掩码截断为 `x.x.x.0/24`，仅注入直连 DoH 通道以保障国内外混合 CDN 命中省内就近节点。

* **AI 边缘可达性粘性优选与晚高峰抗 QoS**：`AI 服务 (_ai_sticky)` 优选池独立采用 `chat.openai.com/cdn-cgi/trace` 边缘探针配合 `30000ms` 粘性容差防止频繁跳 IP；`Hysteria2` 多端口链接缺失跳跃间隔时自动补齐 `30s` 端口跳跃并默认启用 **BBR** 拥塞控制；全模式底层内置 `bittorrent` 嗅探与公共 Tracker 直连护栏防止 P2P 误走机场触发封禁。

## 支持协议矩阵

| 类别 | 核心引擎 | 支持协议与传输特性 | 
| ----- | ----- | ----- | 
| **客户端出站** | **Sing-Box 1.14+ / `sing-box-extended`**（单一主力核心） | VLESS（Reality `X25519MLKEM768` / Post-Quantum `Encryption` / Vision / **XHTTP (SplitHTTP + XMUX + 上下行分离)** / **mKCP** / WS / gRPC / HTTPUpgrade / QUIC）、VMess、Trojan、Shadowsocks（含 SS-2022、SIP003 / ShadowTLS v3）、Hysteria 2（端口跳跃 / BBR / Brutal / Realms）、TUIC v5、AnyTLS、WireGuard、MASQUE、Naive、Snell v4+、SSH、SOCKS5、HTTP（支持 `smux / yamux / h2mux / rmux`、TLS 分片与 SNI 伪造） | 
| **客户端出站** | **独立核心（可选）** | Hysteria 2 官方客户端（支持证书指纹固定 `pinSHA256` / Realms / Gecko）、NaiveProxy（Chromium 网络栈抗深度探测） | 
| **服务端入站** | **Sing-Box (`sing-box-extended`) / Hysteria 2** | VLESS（含 Reality / Decryption / XHTTP / mKCP）、VMess、Trojan、Shadowsocks（含 SS-2022）、Hysteria 2、TUIC、AnyTLS、MASQUE、Naive、SOCKS5、HTTP 入站及多用户管理 | 

## 编译选项与源码编译指南

在 `make menuconfig` 中进入 `LuCI -> 3. Applications -> luci-app-kwall -> Configuration` 按目标平台勾选所需组件：

| 配置项（`CONFIG_PACKAGE_luci-app-kwall_*`） | 功能说明与自动依赖 | 默认值 | 
| ----- | ----- | ----- | 
| `Nftables_Transparent_Proxy` | `fw4 / nftables` 透明代理支持（自动选中 `firewall4`、`nftables`、`kmod-nft-tproxy`、`kmod-nft-socket`、`kmod-nft-nat`、`kmod-nf-reject`、`kmod-nf-reject6`） | `y` | 
| `INCLUDE_ChinaDNS_NG` | 集成 `chinadns-ng`（单节点模式与真实 IP 双并发防污染及动态 `nftset` 写入支持） | `y` | 
| `INCLUDE_SingBox` | 集成 `sing-box`（需 `>= 1.14.0`，强烈推荐软件源提供 `shtorm-7/sing-box-extended` 或 `sing-box-extended-lite` 包以原生支持 `XHTTP / mKCP / VLESS Encryption / Rmux`，并直接支持 OpenWrt `opkg / apk` 在线软件包升级） | `y` | 
| `INCLUDE_Hysteria` | 集成独立 `hysteria` 客户端二进制 | `n` | 
| `INCLUDE_NaiveProxy` | 集成独立 `naiveproxy` 客户端二进制（按目标 CPU 架构自动显示） | `n` | 

### 方式一：通过 `feeds.conf.default` 引入

在 OpenWrt / Kwrt 源码根目录的 `feeds.conf.default` 中添加依赖包仓库与本仓库：

```
src-git kwall_packages https://github.com/Openwrt-Passwall/openwrt-passwall-packages.git;main
src-git kwall_luci https://github.com/kiddin9/luci-app-kwall.git;main

```

更新并安装 feeds：

```
./scripts/feeds update -a
./scripts/feeds install -a -f -p kwall_packages
./scripts/feeds install -a -f -p kwall_luci

```

### 方式二：克隆至 `package/` 目录独立编译

```
git clone --depth=1 https://github.com/Openwrt-Passwall/openwrt-passwall-packages.git package/kwall-packages
git clone --depth=1 https://github.com/kiddin9/luci-app-kwall.git package/luci-app-kwall
make menuconfig
make package/luci-app-kwall/compile V=s

```

## 快速上手

1. **导入订阅并开启简洁分流**：打开 **总览与基本设置**（无节点时自动展开 **万能导入**，或前往 **节点与订阅 -> 订阅与概览** 点击 **+ 添加订阅**），粘贴订阅链接保存拉取；进入 **分流与设备 -> 分流规则** 确认默认通道并开启简洁分流，后续切换节点或修改规则指向均支持 Clash API 零断流热生效。

2. **管理全屋设备直通与白名单**：进入 **分流与设备 -> 设备访问控制**，可按需切换「全屋默认接管 · 黑名单内核直通」或「白名单代理模式」，为 NAS / 下载机设置内核直通、为游戏主机开启高端口直通豁免保 NAT1，或为特定设备绑定独立简洁分流出口（`<30ms` 即时生效）。

3. **与 AdGuardHome / MosDNS 零劫持协同**：在 **系统与高级 -> DNS 高级** 开启 **外置 DNS 协同模式**，将本地暴露的纯净分流 DNS 端口（默认 `127.0.0.1:1253`）设为外置 DNS 唯一上游，即可同时保留客户端真实 IP 统计与 KWall 分流能力。

4. **排障、钉选与脱敏反馈**：通过 **分流与设备** 顶部的 **「试一试」** 可 `<3ms` 静态推演任意设备与域名的双层命中路径；在 **连接与诊断** 中可对实时连接一键钉选规则、执行 **六维并发故障定责**，并在 **系统与高级 -> 系统与维护** 导出两遍语义脱敏诊断包提交至本仓库 Issue。

## 开源许可与版权声明

本项目基于 [GNU General Public License v3.0 (GPL-3.0)](https://www.google.com/search?q=LICENSE) 开源发布：

* Original work Copyright (C) 2018-2020 L-WRT Team

* Original work Copyright (C) 2021-2025 xiaorouji

* Original work Copyright (C) 2026 Openwrt-Passwall Organization

* Modified & independent derivative work Copyright (C) 2026 kiddin9 ([openwrt.ai](https://openwrt.ai))