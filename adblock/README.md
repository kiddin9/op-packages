# OpenWrt Adblock 精简增强版 (`v4.5.10`)

面向 OpenWrt / Kwrt (`25.12+`，兼容 `apk` 与 `opkg`) 深度精简定制的 DNS 级广告屏蔽与防火墙过滤组件，配套 `luci-app-adblock` 原生前端。

## 核心特性
- **开箱即用**：默认处于未启用状态（零开机报错），预置国内精简去重规则源与常用误杀白名单（`boxer.baidu.com`）。
- **多格式规则自动识别与去重**：统一在 `/etc/config/adblock` (`config feed`) 管理订阅源，自动识别并提取：
  - 纯域名 (`Domain`) 与通配符域名 (`*.example.com` / `+.example.com`)
  - `Hosts` (`0.0.0.0` / `127.0.0.1` / `::` 单列或多列域名)
  - `AdGuard` / `ABP` DNS 语法 (`||example.com^` 及安全 DNS 修饰符)
  - `Dnsmasq` (`address=/.../`、`local=/.../`、`server=/.../`)
  - `SmartDNS` (`address /.../#`)
  - `Clash` / `Surge` (`DOMAIN`、`DOMAIN-SUFFIX`) 与 `v2ray` (`domain:`、`full:`)
- **实用增强功能**：支持一键屏蔽国内主流短视频应用/网站、搜索引擎安全搜索 (`SafeSearch`)、每日定时自动更新、`fw4` (`nftables`) IPv4/IPv6 黑名单实时拦截，以及与 `openwrt-passwall` / `passwall2` 独立 DNS 实例联动热重载。
- **轻量 DNS 统计报告**：完整兼容 `tcpdump-mini` 与标准 `tcpdump`，支持按客户端、域名与拦截状态实时检索及一键加入黑白名单。

## 常用命令
```sh
/etc/init.d/adblock start       # 启动服务（优先从内存备份恢复）
/etc/init.d/adblock reload      # 增量拉取并重载订阅规则（支持 ETag 校验）
/etc/init.d/adblock restart     # 完整重启服务并重新生成规则库
/etc/init.d/adblock nftreload   # 仅热重载 nftables 防火墙与 IP 黑名单规则
/etc/init.d/adblock status      # 查看当前运行状态摘要
/etc/init.d/adblock report cli  # 在终端输出 DNS 拦截统计报告
```
