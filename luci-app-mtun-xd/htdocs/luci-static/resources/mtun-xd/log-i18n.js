'use strict';
'require baseclass';

/*
 * MTUN-XD 维护中心运行日志的语言映射。
 *
 * 后端脚本（/usr/sbin/mtun-xd、install.sh、生成器 kit、80 端口 helper）的日志是中文；
 * 页面按当前 LuCI 界面语言显示：
 *   · 中文界面：保留脚本原文，仅把产品名 MTUN-XD 显示为「墨枢云境」
 *   · 英文界面（以及其他语言的回退）：把已知日志行翻译为英文，不再中英文混排
 *
 * 原始 /tmp/mtun-xd.log 保持脚本原样写入（CLI 与故障排查仍读同一份），这里只负责页面
 * 显示。规则是「整行模板 → 英文」；{0}、{1} 是动态值占位，按出现顺序捕获。脚本新增
 * 日志后，generator/tests/unit/log-i18n.test.mjs 会扫描维护中心可达函数，缺映射会失败。
 */

var RULES_RAW = [
	// ── 维护中心：setup 六步 ──────────────────────────────────────────────
	['▶ 1/6 更新组件', '▶ 1/6 Update components'],
	['▶ 2/6 部署核心', '▶ 2/6 Deploy core'],
	['▶ 3/6 初始化默认配置', '▶ 3/6 Initialize default configuration'],
	['▶ 4/6 部署 GEO 数据', '▶ 4/6 Deploy GEO data'],
	['▶ 5/6 部署面板与配置工具', '▶ 5/6 Deploy dashboard and config tool'],
	['▶ 6/6 配置面板转发', '▶ 6/6 Configure dashboard forwarding'],
	['✔ 后端 mtun-xd {0}', '✔ Backend mtun-xd {0}'],
	['⚠️ 后端版本未知', '⚠️ Backend version unknown'],
	['✘ mihomo 核心未就位', '✘ mihomo core unavailable'],
	['✘ 默认配置写入失败', '✘ Failed to write default configuration'],
	['✔ GEO 数据已就位', '✔ GEO data ready'],
	['⚠️ GEO 数据未就绪，内核启动时可能自行拉取', '⚠️ GEO data not ready; the core may try to download it on startup'],
	['✔ 面板 {0}', '✔ Dashboard {0}'],
	['✘ 面板未就位', '✘ Dashboard unavailable'],
	['✔ 配置工具已更新', '✔ Config tool updated'],
	['✘ 配置工具未就位', '✘ Config tool unavailable'],
	['✔ MTUN-XD 安装完成', '✔ MTUN-XD installation complete'],
	['✘ 安装未完成', '✘ Installation incomplete'],
	['详细日志：{0}', 'Detailed log: {0}'],

	// ── 维护中心「更新套件」：后端动作与官方安装器输出 ────────────────────
	['→ 套件：升级', '→ Suite: updating'],
	['✘ 套件：安装脚本下载失败（GitHub 与镜像均不可用）', '✘ Suite: failed to download the installer (GitHub and mirrors unavailable)'],
	['✘ 套件：临时副本写入失败（/tmp 可能已满）', '✘ Suite: failed to write the temporary copy (/tmp may be full)'],
	['▶ 安装 MTUN-XD', '▶ Install MTUN-XD'],
	['▶ 下一步', '▶ Next steps'],
	['▶ 安装器：缺少 curl，先安装', '▶ Installer: curl is missing, installing it first'],
	['▶ pkg 模式：仅替换包文件，不触碰运行组件与 80 端口', '▶ pkg mode: replace package files only; runtime components and port 80 are untouched'],
	['✘ 需要 root 权限（通过 SSH 以 root 执行）', '✘ Root privileges are required (run over SSH as root)'],
	['✘ 安装 curl 失败（apk add curl）', '✘ Failed to install curl (apk add curl)'],
	['✘ 安装 curl 失败（opkg install curl）', '✘ Failed to install curl (opkg install curl)'],
	['✘ 安装器需要 curl，但系统没有 apk/opkg；请先手动安装 curl', '✘ The installer requires curl, but the system has no apk/opkg; install curl manually first'],
	['✘ curl 装了但 PATH 里仍找不到', '✘ curl was installed but is still not found in PATH'],
	['✘ 后台安装：缺少 curl', '✘ Background install: curl is missing'],
	['✘ 后台安装：安装脚本下载失败', '✘ Background install: failed to download the installer'],
	['✔ 后台安装已开始（SSH 断开不影响）', '✔ Background installation started (SSH disconnection does not affect it)'],
	['⚠️ 后台安装已开始，但本机没有可用的 setsid / nohup：SSH 断开安装会中断，请保持连接', '⚠️ Background installation started, but setsid / nohup is unavailable: disconnecting SSH will interrupt it; keep the session open'],
	['日志：tail -f {0}', 'Log: tail -f {0}'],
	['结果：mtun-xd install-log', 'Result: mtun-xd install-log'],
	['✘ 另一个安装正在进行，稍后再试', '✘ Another installation is in progress; try again later'],
	['✘ 既没有 apk 也没有 opkg —— 该系统不属于 OpenWrt 系', '✘ Neither apk nor opkg is available — this system is not OpenWrt-based'],
	['✘ 无法创建临时目录 {0}', '✘ Cannot create the temporary directory {0}'],
	['（包管理器输出：/tmp/mtun-xd.pm.log）', '(package manager output: /tmp/mtun-xd.pm.log)'],
	['✔ 可选 80 端口适配 mtun-xd-expose {0}', '✔ Optional 80-port adapter mtun-xd-expose {0}'],
	['✔ LuCI 前端 luci-app-mtun-xd {0}', '✔ LuCI frontend luci-app-mtun-xd {0}'],
	['首次使用请在 LuCI 打开「服务 → 墨枢云境 → 维护中心」，点击「安装 / 修复运行组件」，', 'For first use, open Services → MTUN-XD → Maintenance Center in LuCI and click "Install / repair runtime",'],
	['或 SSH 执行：/usr/sbin/mtun-xd setup', 'or run over SSH: /usr/sbin/mtun-xd setup'],
	['首次安装与开机不会自动下载运行组件；只有显式操作后才会下载并校验 SHA-256。', 'Installation and first boot do not download runtime components; they are downloaded and verified against the official SHA-256 only after an explicit action.'],
	['✘ 套件：最新版本号获取失败（无法连接 GitHub）—— 可手动下载安装包后安装，见 README', '✘ Suite: failed to get the latest version (cannot reach GitHub) — download the packages manually and install them; see README'],
	['✘ 套件：最新版本号异常（{0}），拒绝继续', '✘ Suite: invalid latest version ({0}); refusing to continue'],
	['✔ 已是最新版本，包文件完整（跳过下载）', '✔ Already at the latest version with complete package files (download skipped)'],
	['⚠️ 发现未登记的旧版套件文件；若安装报文件冲突，请先移除旧单包后重试', '⚠️ Untracked legacy suite files found; if installation reports a file conflict, remove the old single package first and retry'],
	['✘ 套件：{0} 的官方 SHA-256 摘要获取失败，拒绝安装', '✘ Suite: failed to get the official SHA-256 for {0}; installation refused'],
	['✘ 套件：系统里没有 sha256sum / openssl，无法校验 {0}', '✘ Suite: neither sha256sum nor openssl is available; cannot verify {0}'],
	['✘ 套件：{0} 校验失败（可能下载不完整，请重新执行）', '✘ Suite: verification failed for {0} (the download may be incomplete; run again)'],
	['✔ 已下载并校验 3 个安装包', '✔ Downloaded and verified 3 packages'],
	['⚠️ 检测到旧单包 luci-app-mtun-xd（含后端），先移除旧包再安装新三包', '⚠️ Detected the legacy single package luci-app-mtun-xd (includes backend); removing it before installing the three new packages'],
	['✘ 旧单包移除失败 —— 请先手动执行 {0}，再重新运行本脚本', '✘ Failed to remove the legacy single package — run {0} manually, then re-run this script'],
	['✘ 旧单包仍存在 —— 请先手动执行 {0}，再重新运行本脚本', '✘ The legacy single package is still present — run {0} manually, then re-run this script'],
	['✔ 旧单包已移除（安装器未清理运行数据）', '✔ Legacy single package removed (the installer did not clean runtime data)'],
	['✘ 安装包下载失败：{0}（GitHub 与镜像均不可用）—— 可手动下载三包后离线安装，见 README「离线安装」', '✘ Package download failed: {0} (GitHub and mirrors unavailable) — download the three packages and install offline; see README "Offline installation"'],
	['✘ 安装包下载失败：{0}（CF、GitHub 与镜像均不可用）—— 可手动下载三包后离线安装，见 README「离线安装」', '✘ Package download failed: {0} (CF, GitHub and mirrors unavailable) — download the three packages and install offline; see README "Offline installation"'],
	['✘ 套件：包无法读取', '✘ Suite: cannot read the package'],
	['✘ 套件：包内含不安全路径', '✘ Suite: the package contains an unsafe path'],
	['✘ 套件：包解不开', '✘ Suite: cannot extract the package'],
	['✘ 套件：包里没有 data.tar.gz', '✘ Suite: data.tar.gz is missing from the package'],
	['✘ 套件：data.tar.gz 无法读取', '✘ Suite: cannot read data.tar.gz'],
	['✘ 套件：data.tar.gz 内含不安全路径', '✘ Suite: data.tar.gz contains an unsafe path'],
	['✘ 套件：无法备份 /etc/config/mtun-xd', '✘ Suite: cannot back up /etc/config/mtun-xd'],
	['✘ 套件：铺文件失败', '✘ Suite: failed to write files'],
	['✘ 套件：无法保留 /etc/config/mtun-xd', '✘ Suite: cannot preserve /etc/config/mtun-xd'],
	['✘ 安装包缺失：{0}', '✘ Package missing: {0}'],
	['✘ pkg 模式：无法写入临时标记 {0}', '✘ pkg mode: cannot write the temporary marker {0}'],
	['⚠️ apk update 未成功，继续使用本地安装包', '⚠️ apk update did not succeed; continuing with local packages'],
	['⚠️ 安装核对未通过（{0}），尝试强制重新安装', '⚠️ Install verification failed ({0}); trying a forced reinstall'],
	['✘ 套件：安装核对失败（{0}）{1}', '✘ Suite: install verification failed ({0}){1}'],
	['⚠️ opkg update 未成功，继续使用本地安装包', '⚠️ opkg update did not succeed; continuing with local packages'],
	['✘ 套件：安装失败{0}', '✘ Suite: installation failed{0}'],
	['✘ 套件：安装后版本不一致（期望 {0}；实际：{1}）{2}', '✘ Suite: installed versions do not match after installation (expected {0}; actual: {1}){2}'],
	['✘ 套件：补文件失败（{0}）', '✘ Suite: failed to restore files ({0})'],
	['✘ 套件：安装后仍缺文件：{0}', '✘ Suite: files are still missing after installation: {0}'],
	['⚠️ 配置工具：未对齐（网络异常）—— 之后重新执行更新套件', '⚠️ Config tool: not aligned (network error) — update the suite again later'],
	['✔ 套件升级完成：已装{0}（核心 / 面板 / GEO 未改动）', '✔ Suite update complete: installed {0} (core / dashboard / GEO unchanged)'],
	['⚠️ 套件升级完成：已装{0}（收尾对齐未完成；核心 / 面板 / GEO 未改动）', '⚠️ Suite update complete: installed {0} (final alignment incomplete; core / dashboard / GEO unchanged)'],
	['✔ 仅替换包文件：运行组件与 80 端口未改动', '✔ Package files replaced only: runtime components and port 80 unchanged'],
	['✔ 安装完成', '✔ Installation complete'],

	// ── 默认配置 / 核心 / GEO / 面板 / 配置工具 ──────────────────────────
	['→ 默认配置：铺一份', '→ Default configuration: creating one'],
	['✘ 默认配置：写入失败', '✘ Default configuration: write failed'],
	['→ 核心：获取新版本', '→ Core: checking for updates'],
	['✘ 核心：版本号获取失败（网络异常）', '✘ Core: failed to get the version (network error)'],
	['→ 核心：拉取{0}', '→ Core: downloading {0}'],
	['✘ 核心：不支持的架构（{0}）', '✘ Core: unsupported architecture ({0})'],
	['⚠️ 核心：{0} 的官方 SHA-256 获取失败，改用下一个候选', '⚠️ Core: failed to get the official SHA-256 for {0}, trying the next candidate'],
	['⚠️ 下载或校验失败，改用下一个候选', '⚠️ Download or verification failed, trying the next candidate'],
	['⚠️ 解压失败，改用下一个候选', '⚠️ Extraction failed, trying the next candidate'],
	['⚠️ 该二进制无法在本机运行，改用下一个候选', '⚠️ This binary cannot run on this device, trying the next candidate'],
	['✘ 核心：落盘失败', '✘ Core: failed to write the binary'],
	['✘ 核心：所有候选均失败', '✘ Core: all candidates failed'],
	['✔ 核心：已有{0}', '✔ Core: already installed {0}'],
	['→ 核心：下载核心', '→ Core: downloading core'],
	['✔ 核心：已装{0}', '✔ Core: installed {0}'],
	['✔ 核心：由独立包 mihomo 提供，请通过 apk/opkg 更新', '✔ Core: provided by the separate mihomo package; update it via apk/opkg'],
	['✔ 核心：已是{0}', '✔ Core: already up to date ({0})'],
	['⚠️ 核心：版本是{0}，但未在运行 —— 重新安装', '⚠️ Core: version {0} is installed but not running — reinstalling'],
	['→ 核心：{0} → {1}', '→ Core: {0} → {1}'],
	['✘ 核心：备份旧版本失败（磁盘可能已满）—— 已停止升级，现有核心未改动', '✘ Core: failed to back up the old version (disk may be full) — upgrade stopped, current core untouched'],
	['✔ 已回滚', '✔ Rolled back'],
	['→ 核心：等待内核启动…', '→ Core: waiting for the core to start…'],
	['✘ 核心：未能启动，正在回滚', '✘ Core: failed to start, rolling back'],
	['✘ 回滚失败：无法写回 {0}（备份保留在 {1}）', '✘ Rollback failed: cannot write back {0} (backup kept at {1})'],
	['✔ 已回滚到 {0}', '✔ Rolled back to {0}'],
	['✘ 回滚后仍未启动（旧核心也起不来）', '✘ Still not running after rollback (the old core does not start either)'],
	['已回到旧版本，备份保留在 {0}', 'Reverted to the old version; backup kept at {0}'],
	['已回到旧版本 {0}（无法另存备份，磁盘可能已满）', 'Reverted to the old version {0} (could not save a backup; disk may be full)'],
	['最近日志（{0}）：', 'Recent log ({0}):'],
	['单独校验：{0}', 'Verify manually: {0}'],
	['✘ 无旧版本可回滚（升级前没有 {0}）', '✘ No old version to roll back to (there was no {0} before the upgrade)'],
	['✘ 解压失败', '✘ Extraction failed'],
	['✘ 解压后缺少 index.html，已中止（原面板未改动）', '✘ index.html is missing after extraction; aborted (existing dashboard untouched)'],
	['✘ 面板：暂存目录移动失败', '✘ Dashboard: failed to move the staging directory'],
	['✘ 面板：包内版本号读取失败，已中止', '✘ Dashboard: failed to read the version inside the package; aborted'],
	['✔ 面板：已装 {0}（上游标记 {1}，SHA-256 已校验；内容相同，未替换）', '✔ Dashboard: installed {0} (upstream tag {1}, SHA-256 verified; content identical, not replaced)'],
	['⚠️ 面板：上游标记 {0}、包内实为 {1}（SHA-256 已校验）', '⚠️ Dashboard: upstream tag {0}, package contains {1} (SHA-256 verified)'],
	['⚠️ 面板：上次替换未完成，已恢复原面板', '⚠️ Dashboard: previous replacement was incomplete; restored the original dashboard'],
	['✘ 铺暂存目录失败（{0}）', '✘ Failed to populate the staging directory ({0})'],
	['✘ 配置工具目录无法迁移', '✘ Failed to migrate the config tool directory'],
	['✘ 面板：备份旧面板失败，已停止（现有面板未改动）', '✘ Dashboard: failed to back up the old dashboard; stopped (existing dashboard untouched)'],
	['✘ 替换失败，已恢复原面板', '✘ Replacement failed; restored the original dashboard'],
	['✘ 面板：替换后的面板不完整，已恢复原面板', '✘ Dashboard: the replaced dashboard is incomplete; restored the original dashboard'],
	['✔ 面板：已装 {0}', '✔ Dashboard: installed {0}'],
	['⚠️ 面板：写盘 / 订阅接口没挂上（{0}、{1}）—— 检查 /www 是否可写', '⚠️ Dashboard: write / subscription endpoints are not linked ({0}, {1}) — check that /www is writable'],
	['⚠️ 配置工具：写盘 / 订阅接口没挂上（{0}、{1}）—— 检查 /www 是否可写', '⚠️ Config tool: write / subscription endpoints are not linked ({0}, {1}) — check that /www is writable'],
	['→ 面板：补配置工具', '→ Dashboard: restoring the config tool'],
	['✘ 配置工具：安装失败（网络异常）—— 请之后手动执行 mtun-xd tool', '✘ Config tool: installation failed (network error) — run mtun-xd tool manually later'],
	['→ 面板：获取新版本', '→ Dashboard: checking for updates'],
	['✘ 面板：版本号获取失败（网络异常）', '✘ Dashboard: failed to get the version (network error)'],
	['✔ 面板：已是 {0}', '✔ Dashboard: already up to date ({0})'],
	['→ 面板：拉取 {0}', '→ Dashboard: downloading {0}'],
	['✘ 面板：官方 SHA-256 获取失败，拒绝下载', '✘ Dashboard: failed to get the official SHA-256; download refused'],
	['✘ 面板：下载或校验失败（镜像均不可用）', '✘ Dashboard: download or verification failed (no mirror available)'],
	['✔ 面板：由独立包 metacubexd 提供，请通过 apk/opkg 更新', '✔ Dashboard: provided by the separate metacubexd package; update it via apk/opkg'],
	['✔ 配置工具：由独立包 mtun-xd-generator 提供，请通过 apk/opkg 更新', '✔ Config tool: provided by the separate mtun-xd-generator package; update it via apk/opkg'],
	['→ 配置工具：更新', '→ Config tool: updating'],
	['✘ 配置工具：下载内容不是安装脚本，已中止', '✘ Config tool: downloaded content is not an installer; aborted'],
	['✘ 配置工具：官方摘要获取失败（{0}，GitHub 网络异常）', '✘ Config tool: failed to get the official digest ({0}, GitHub network error)'],
	['✘ 配置工具：{0} 下载或校验失败（官方摘要 {1} ／ 实际 {2}），已中止', '✘ Config tool: {0} download or verification failed (official digest {1} / actual {2}); aborted'],
	['→ GitHub Release 可能仍在发布中，请 1–2 分钟后重试', '→ The GitHub Release may still be publishing; retry in 1–2 minutes'],
	['✘ 配置工具：安装脚本返回成功，但文件未写入', '✘ Config tool: installer returned success but files were not written'],
	['✘ 配置工具：安装失败', '✘ Config tool: installation failed'],
	['→ GEO 数据：下载中', '→ GEO data: downloading'],
	['✘ GEO 数据：geosite.dat 下载失败', '✘ GEO data: geosite.dat download failed'],
	['✘ GEO 数据：geoip.metadb 下载失败', '✘ GEO data: geoip.metadb download failed'],
	['✔ GEO 数据：已就位', '✔ GEO data: ready'],
	['⚠️ GEO 数据：下载失败（网络异常），内核启动时会自行重试', '⚠️ GEO data: download failed (network error); the core will retry on startup'],
	['⚠️ 面板：更新失败（网络异常），保留现有面板', '⚠️ Dashboard: update failed (network error); keeping the existing dashboard'],
	['⚠️ TUN：未就绪 —— 内核可能无法启动（详见上方说明）', '⚠️ TUN: not ready — the core may fail to start (see above)'],
	['⚠️ 配置校验超时（可能有 rule-provider 无法拉取）—— 继续', '⚠️ Config validation timed out (a rule-provider may be unreachable) — continuing'],
	['✘ 配置校验未通过（{0}）：', '✘ Config validation failed ({0}):'],
	['配置未改动、服务未重启 —— 修改 config.yaml 后重新执行 mtun-xd setup', 'Configuration unchanged, service not restarted — fix config.yaml and run mtun-xd setup again'],
	['（mihomo -t 无输出，退出码 {0}；无输出常见于超时或被系统终止）', '(mihomo -t produced no output, exit code {0}; no output usually means a timeout or external kill)'],
	['⚠️ 服务无法启动（查看 logread）', '⚠️ Service failed to start (check logread)'],
	['⚠️ 服务：/etc/init.d/mihomo 缺失（套件包不完整）', '⚠️ Service: /etc/init.d/mihomo is missing (incomplete suite package)'],
	['⚠️ 配置工具：未对齐（网络异常）—— 之后重新执行 mtun-xd setup', '⚠️ Config tool: not aligned (network error) — run mtun-xd setup again later'],
	['⚠️ 核心未运行（/etc/init.d/mihomo restart 查看输出）', '⚠️ Core is not running (run /etc/init.d/mihomo restart to see output)'],

	// ── 预检 / TUN / 空间 ────────────────────────────────────────────────
	['⚠️ 系统时间是 {0} 年 —— HTTPS 会证书报错，先校准时间（ntpd 或手动 date）', '⚠️ System year is {0} — HTTPS certificates will fail; fix the clock first (ntpd or date)'],
	['✘ 缺 {0}（拉核心 / 铺面板要用）', '✘ Missing {0} (needed to download the core / deploy the dashboard)'],
	['✘ 缺 sha256sum / openssl（下载核心和面板要先校验官方 SHA-256）', '✘ Missing sha256sum / openssl (the official SHA-256 must be verified before downloading the core and dashboard)'],
	['✘ {0}：磁盘空间不够（剩 {1}MB，要 {2}MB）', '✘ {0}: not enough disk space ({1} MB free, {2} MB required)'],
	['→ TUN：本机缺少 /dev/net/tun，先行创建', '→ TUN: /dev/net/tun is missing, creating it first'],
	['⚠️ TUN：缺少 tun 驱动或 kmod-tun 模块，无法创建 /dev/net/tun', '⚠️ TUN: tun driver or kmod-tun module is missing; cannot create /dev/net/tun'],
	['请用软件包管理器安装 kmod-tun 后重试；或改用已启用 tun 的固件 / 将 tun.enable 改为 false', 'Install kmod-tun with the package manager and retry, or use firmware with tun enabled / set tun.enable to false'],
	['⚠️ TUN：tun 驱动已存在，但无法创建 /dev/net/tun（请检查 /dev 可写性与 mknod 权限）', '⚠️ TUN: tun driver exists, but /dev/net/tun cannot be created (check /dev writability and mknod permissions)'],
	['✔ TUN：已就绪（重启后自动重建 /dev/net/tun）', '✔ TUN: ready (/dev/net/tun will be recreated after reboot)'],

	// ── 80 端口挂载 ──────────────────────────────────────────────────────
	['→ 80 端口：固件已恢复原生能力，从 HAProxy 迁回 uhttpd', '→ Port 80: firmware has native support again; migrating from HAProxy back to uhttpd'],
	['✔ 80 端口：已挂好（HAProxy）', '✔ Port 80: mounted (HAProxy)'],
	['✔ 80 端口：已挂好（nginx {0}）', '✔ Port 80: mounted (nginx {0})'],
	['→ 80 端口：nginx 前端，走随包的适配脚本', '→ Port 80: nginx frontend, using the bundled adapter script'],
	['✔ 80 端口：已挂好（nginx）', '✔ Port 80: mounted (nginx)'],
	['✘ 80 端口：nginx 适配失败（详见上方输出；如需还原，请执行 mtun-xd expose off）', '✘ Port 80: nginx adaptation failed (see output above; run mtun-xd expose off to revert)'],
	['→ 80 端口：uhttpd 无原始流代理，使用 HAProxy 路径分流（{0}）', '→ Port 80: uhttpd lacks raw stream proxy support; using HAProxy path routing ({0})'],
	['✔ 80 端口：已挂好（HAProxy {0}）', '✔ Port 80: mounted (HAProxy {0})'],
	['✘ 80 端口：HAProxy 分流失败（详见上方输出；面板需自行暴露到局域网）', '✘ Port 80: HAProxy routing failed (see output above; expose the dashboard to the LAN manually)'],
	['⚠️ 80 端口：uhttpd 不带原始流代理 —— 跳过（面板需自行暴露到局域网）', '⚠️ Port 80: uhttpd lacks raw stream proxy support — skipped (expose the dashboard to the LAN manually)'],
	['⚠️ 80 端口：没有 uhttpd、也没有 nginx —— 跳过（面板需自行暴露到局域网）', '⚠️ Port 80: neither uhttpd nor nginx found — skipped (expose the dashboard to the LAN manually)'],
	['✔ 80 端口：已挂好（{0}，内核已恢复应答）', '✔ Port 80: mounted ({0}, core responding again)'],
	['✔ 80 端口：已挂好（{0}，内核重启中）', '✔ Port 80: mounted ({0}, core restarting)'],
	['✔ 80 端口：已挂好（{0}）', '✔ Port 80: mounted ({0})'],
	['⚠️ 80 端口：已挂载，但内核未运行（启动后生效）', '⚠️ Port 80: mounted, but the core is not running (takes effect once started)'],
	['→ 80 端口：挂上内核的口子', '→ Port 80: exposing the core endpoint'],
	['✘ 80 端口：uci 写入失败', '✘ Port 80: failed to write UCI'],
	['✘ 80 端口：uci commit 失败', '✘ Port 80: UCI commit failed'],
	['✘ 80 端口：uhttpd 重启失败（看 logread）', '✘ Port 80: uhttpd restart failed (check logread)'],
	['✘ 80 端口：已挂载但访问不通（/ui/ → {0}）', '✘ Port 80: mounted but not reachable (/ui/ → {0})'],
	['已回退本次 80 端口挂载，避免残留 /ui/ 502', 'Reverted this port 80 mount to avoid a lingering /ui/ 502'],
	['⚠️ 80 端口回退失败，请执行 mtun-xd expose off', '⚠️ Port 80 rollback failed; run mtun-xd expose off'],
	['⚠️ 80 端口：配置校验未通过，跳过挂载（避免 /ui/ 502）', '⚠️ Port 80: config validation failed; skipping mount (to avoid a /ui/ 502)'],
	['⚠️ 80 端口：曾手动关闭（expose off）—— 如需开启，请执行 mtun-xd expose on', '⚠️ Port 80: previously disabled via expose off — run mtun-xd expose on to enable it'],
	['… 80 端口：等内核 API 应答（最多 {0} 秒）', '… Port 80: waiting for the core API (up to {0} seconds)'],
	['⚠️ 80 端口：内核 API 未应答，跳过挂载（避免 /ui/ 502）', '⚠️ Port 80: core API is not responding; skipping mount (to avoid a /ui/ 502)'],
	['⚠️ 80 端口：已挂载（{0}），内核未运行（启动后生效）', '⚠️ Port 80: mounted ({0}), core not running (takes effect once started)'],
	['⚠️ 80 端口：配置校验未通过，保留现有挂载（修复 config.yaml 后重跑 setup；仍 502 先 mtun-xd expose off）', '⚠️ Port 80: config validation failed; keeping the existing mount (fix config.yaml and rerun setup; if 502 persists, run mtun-xd expose off first)'],
	['⚠️ 80 端口未挂载：配置校验未通过（先修复 config.yaml）', '⚠️ Port 80 not mounted: config validation failed (fix config.yaml first)'],
	['⚠️ 80 端口转发曾被手动关闭，保持关闭', '⚠️ Port 80 forwarding was manually disabled; keeping it disabled'],
	['⚠️ 80 端口：本次挂载未生效（{0}），现有挂载保持不动', '⚠️ Port 80: this mount did not take effect ({0}); keeping the existing mount'],
	['⚠️ 80 端口未挂载：{0}（面板仅本机 {1} 可访问）', '⚠️ Port 80 not mounted: {0} (dashboard available only on {1})'],
	['⚠️ 找不到可执行的 HAProxy 适配脚本：{0}', '⚠️ Cannot find the executable HAProxy adapter script: {0}'],

	// ── 状态输出（失败汇总 / status） ────────────────────────────────────
	['内核：已安装，但版本号无法读取（运行中）', 'Core: installed (version unavailable, running)'],
	['内核：已安装，但版本号无法读取（未运行）', 'Core: installed (version unavailable, not running)'],
	['内核：已安装，但版本号无法读取', 'Core: installed (version unavailable)'],
	['内核：未安装', 'Core: not installed'],
	['内核：{0}（运行中）', 'Core: {0} (running)'],
	['内核：{0}（未运行）', 'Core: {0} (not running)'],
	['内核：{0}', 'Core: {0}'],
	['面板：已安装，但版本号无法读取', 'Dashboard: installed (version unavailable)'],
	['面板：未安装', 'Dashboard: not installed'],
	['面板：{0}', 'Dashboard: {0}'],
	['MTUN-XD：已安装，但版本号无法读取', 'MTUN-XD: installed (version unavailable)'],
	['MTUN-XD：未安装', 'MTUN-XD: not installed'],
	['MTUN-XD：{0}', 'MTUN-XD: {0}'],
	['运行组件：已就绪', 'Runtime components: ready'],
	['运行组件：未安装', 'Runtime components: not installed'],
	['监听：实际 {0} ／ config.yaml 里是 {1}（修改后需 /etc/init.d/mihomo restart 才生效）', 'Listen: actual {0} / config.yaml has {1} (restart via /etc/init.d/mihomo restart to apply)'],
	['状态：运行中', 'Status: Running'],
	['状态：已停止', 'Status: Stopped'],
	['状态：启动中', 'Status: Starting'],
	['状态：停止中', 'Status: Stopping'],
	['状态：更新中', 'Status: Updating'],
	['状态：异常', 'Status: Error'],
	['状态：{0}', 'Status: {0}'],

	// ── 配置工具安装脚本（generator.sh，随 kit 下发） ────────────────────
	['⚠️ 配置工具：清 cron 那行失败（保留原 crontab 不动）', '⚠️ Config tool: failed to remove the cron line (original crontab kept)'],
	['⚠️ 本机既未安装 sha256sum，也未安装 openssl —— 配置工具内部入口无法生成', '⚠️ Neither sha256sum nor openssl is installed — the config tool entry point cannot be generated'],
	['→ 配置工具内部入口文件已迁移（{0}）', '→ Config tool entry file migrated ({0})'],
	['⚠️ 配置工具：内部入口文件无法写入（{0}）—— 跳过', '⚠️ Config tool: cannot write the entry file ({0}) — skipped'],
	['⚠️ 配置工具：内部入口配置无法写入 gate.js（页面中对应标记缺失）', '⚠️ Config tool: cannot write the entry config to gate.js (marker missing on the page)'],
	['⚠️ 另一个套件操作正在进行，稍后再试', '⚠️ Another suite operation is in progress; try again later'],
	['✘ {0} 不在或者是空的', '✘ {0} is missing or empty'],
	['✘ 下载失败', '✘ Download failed'],
	['✘ 下载内容为空', '✘ Downloaded content is empty'],
	['✘ 旧目录无法移走（{0} 被占用）', '✘ Cannot move the old directory ({0} is in use)'],
	['✘ 替换失败，已恢复原目录', '✘ Replacement failed; restored the original directory'],
	['⚠️ 没有 curl，配置工具的「拉取订阅」会失败（opkg install curl ca-bundle）', '⚠️ curl is not installed; subscription retrieval in the config tool will fail (opkg install curl ca-bundle)'],
	['✘ 配置工具：写盘接口没挂上（/www/cgi-bin/mihomo-apply）—— 检查 /www 是否可写', '✘ Config tool: write endpoint is not linked (/www/cgi-bin/mihomo-apply) — check that /www is writable'],
	['✘ 配置工具：订阅拉取接口没挂上（/www/cgi-bin/mihomo-sub）—— 检查 /www 是否可写', '✘ Config tool: subscription endpoint is not linked (/www/cgi-bin/mihomo-sub) — check that /www is writable'],
	['⚠️ 配置工具：页面已就位，但「载入配置文件」的写盘口没挂上', '⚠️ Config tool: the page is in place, but the write endpoint for "Load config" is not linked'],
	['✔ 配置工具：已就位', '✔ Config tool: ready'],
	['✔ 已清理完成', '✔ Cleanup complete'],
	['配置生成器', 'Config generator'],
	['[1] 安装生成器', '[1] Install generator'],
	['[2] 卸载生成器', '[2] Uninstall generator'],
	['[0] 退出', '[0] Exit'],
	['选择:', 'Select:'],
	['无法读取终端 —— 请附带动作重新执行：i 安装 / u 卸载', 'Cannot read terminal — run again with an action: i install / u uninstall'],
	['无效', 'Invalid'],

	// ── 80 端口 nginx 适配 helper ─────────────────────────────────────────
	['✘ uci 写不进 {0}.main.proxy_prefix', '✘ Cannot write {0}.main.proxy_prefix in UCI'],
	['→ TUN：装 kmod-tun', '→ TUN: installing kmod-tun'],
	['→ 写盘口：固件缺少 uhttpd，自动安装', '→ Write endpoint: uhttpd is missing from the firmware, installing it automatically'],
	['✔ 防火墙：清掉失效的 PassWall2 include', '✔ Firewall: removed the stale PassWall2 include'],
	['⚠️ 防火墙：fw4 reload 返回 {0}', '⚠️ Firewall: fw4 reload returned {0}'],
	['✔ TUN：运行中', '✔ TUN: running'],
	['→ TUN：检查内核模块', '→ TUN: checking kernel modules'],
	['✘ TUN：kmod-tun 无法安装（软件源中不存在）', '✘ TUN: kmod-tun cannot be installed (not in the package feeds)'],
	['✘ TUN：/dev/net/tun 无法创建', '✘ TUN: /dev/net/tun cannot be created'],
	['⚠️ TUN：fw4 未通过，TUN 可能无法启动', '⚠️ TUN: fw4 did not pass; TUN may fail to start'],
	['→ 内核：重启并等 TUN', '→ Core: restarting and waiting for TUN'],
	['✘ 内核：重启失败', '✘ Core: restart failed'],
	['✔ TUN：已启动（Meta）', '✔ TUN: started (Meta)'],
	['✘ TUN：未启动（logread -e mihomo | grep -i tun）', '✘ TUN: not started (logread -e mihomo | grep -i tun)'],
	['✔ 环境：nginx 占用 80', '✔ Environment: nginx owns port 80'],
	['✘ 环境：80 不是 nginx', '✘ Environment: port 80 is not nginx'],
	['⚠️ uhttpd 带原始流代理 —— 本机应使用 mtun-xd expose on，不需要本脚本', '⚠️ uhttpd has raw stream proxy support — use mtun-xd expose on on this device; this script is not needed'],
	['→ 写盘口：127.0.0.1:{0} → {1}', '→ Write endpoint: 127.0.0.1:{0} → {1}'],
	['→ 80 端口：/ui/ → {0}（内核地址 {1}）', '→ Port 80: /ui/ → {0} (core address {1})'],
	['→ 套件：expose {0}', '→ Suite: expose {0}'],
	['✘ 需要 root 权限', '✘ root privileges are required'],
	['⚠️ uhttpd 已带原始流代理 —— 本机应使用 mtun-xd expose on，本脚本不动', '⚠️ uhttpd already has raw stream proxy support — use mtun-xd expose on on this device; this script will not change anything'],
	['✘ 80 端口不是 nginx（pidof nginx 无输出）—— 本机不适用本脚本', '✘ Port 80 is not nginx (pidof nginx returned nothing) — this script does not apply to this device'],
	['✘ 没有 /etc/config/nginx —— 不是 nginx 前端', '✘ /etc/config/nginx is missing — this is not an nginx frontend'],
	['✘ 配置工具未安装（{0} 缺失）—— 请先执行 mtun-xd tool', '✘ Config tool is not installed ({0} is missing) — run mtun-xd tool first'],
	['✘ 缺少 uhttpd 且自动安装失败 —— 本方案由 uhttpd 承载 CGI 写盘口，请手动安装后重试（opkg install uhttpd；apk 固件用 apk add uhttpd）', '✘ uhttpd is missing and automatic installation failed — this setup uses uhttpd for the CGI write endpoint; install it manually and retry (opkg install uhttpd; on apk firmware use apk add uhttpd)'],
	['✘ 127.0.0.1:{0} 已被占用 —— 将脚本中的 CGI_PORT 改为空闲端口后重试', '✘ 127.0.0.1:{0} is already in use — change CGI_PORT in the script to a free port and retry'],
	['⚠️ 内核未应答（{0}）—— 先按该地址挂载，内核启动后即可访问', '⚠️ Core is not responding ({0}) — mounting this address first; it will be reachable once the core starts'],
	['→ 写盘口：uhttpd 127.0.0.1:{0}', '→ Write endpoint: uhttpd 127.0.0.1:{0}'],
	['✘ uci commit {0} 失败', '✘ UCI commit {0} failed'],
	['✘ uhttpd 无法启动 —— 请查看 logread -e uhttpd；若仍无法解决，请执行 {0} off', '✘ uhttpd failed to start — check logread -e uhttpd; if it still fails, run {0} off'],
	['✘ 写盘接口未执行 CGI（HTTP {0}）—— 请查看 logread -e uhttpd；若仍无法解决，请执行 {1} off', '✘ Write endpoint did not execute the CGI (HTTP {0}) — check logread -e uhttpd; if it still fails, run {1} off'],
	['✔ 写盘口：127.0.0.1:{0}', '✔ Write endpoint: 127.0.0.1:{0}'],
	['⚠️ nginx：发现旧版 locations（{0}），已备份到 {1} 并停用', '⚠️ nginx: found legacy locations ({0}); backed up to {1} and disabled'],
	['⚠️ nginx：旧版 locations 无法移走：{0}', '⚠️ nginx: could not move legacy locations out of the way: {0}'],
	['✘ nginx 配置校验未通过（已还原）—— 详见上方错误；若仍无法解决，请执行 {0} off', '✘ nginx configuration validation failed (reverted) — see the errors above; if it still fails, run {0} off'],
	['✘ nginx reload 失败（请查看 logread -e nginx）', '✘ nginx reload failed (check logread -e nginx)'],
	['✘ nginx reload 失败（已还原；请查看 logread -e nginx）', '✘ nginx reload failed (reverted; check logread -e nginx)'],
	['✘ 80 端口不通（/ui/ 未返回 200，nginx 配置已还原）—— 请执行 /etc/init.d/mihomo restart 后重试；仍失败请执行 {0} off', '✘ Port 80 is unreachable (/ui/ did not return 200; nginx configuration reverted) — run /etc/init.d/mihomo restart and retry; if it still fails, run {0} off'],
	['✘ 80 端口的写盘接口不通（GET 未返回 405，已还原 nginx 配置）—— 请查看 logread -e nginx；若仍无法解决，请执行 {0} off', '✘ The port 80 write endpoint is unreachable (GET did not return 405; nginx configuration reverted) — check logread -e nginx; if it still fails, run {0} off'],
	['✔ 套件：expose {0}', '✔ Suite: expose {0}'],
	['✘ 本脚本尚未安装过（缺少 {0}）', '✘ This script has not been installed yet ({0} is missing)'],
	['✔ 已关闭：已移除 nginx 配置，uhttpd 已还原', '✔ Disabled: nginx configuration removed and uhttpd restored'],
	['✔ 已卸载', '✔ Uninstalled'],
	['✘ 用法：{0} [install|on|off|status|uninstall]', '✘ Usage: {0} [install|on|off|status|uninstall]'],

	// ── 80 端口 HAProxy 适配 helper ──────────────────────────────────────
	['（读不到 /proc/net/tcp，无法确认 80 的持有者）', '(cannot read /proc/net/tcp; cannot confirm who owns port 80)'],
	['（/proc/net/tcp6 不可读，IPv6 侧无法确认）', '(/proc/net/tcp6 is unreadable; IPv6 side cannot be confirmed)'],
	['（80 上没有任何监听）', '(nothing is listening on port 80)'],
	['（持有 80 的进程不是 uhttpd）', '(the process holding port 80 is not uhttpd)'],
	['✘ 自有 HAProxy 无法停止，保留状态，不继续回滚', '✘ Cannot stop the suite-owned HAProxy instance; keeping the current state and stopping rollback'],
	['✘ 回滚后 80 端口未恢复；保留 {0}，修复后再处理', '✘ Port 80 did not recover after rollback; kept {0}, fix the issue and retry'],
	['✘ 备份 uhttpd 失败', '✘ Failed to back up uhttpd'],
	['✘ uhttpd 未监听 80，拒绝接管（可能是非标准端口配置）', '✘ uhttpd is not listening on port 80; refusing to take over (non-standard port configuration)'],
	['✘ uhttpd 主服务是停用的 —— 不能走 HAProxy 分流（先把 LuCI 恢复）', '✘ The uhttpd main service is disabled — cannot use HAProxy routing (restore LuCI first)'],
	['✘ HAProxy 安装失败（检查软件源/网络）', '✘ HAProxy installation failed (check the package feeds and network)'],
	['✘ 刷新 uhttpd 快照失败', '✘ Failed to refresh the uhttpd snapshot'],
	['✘ 当前 uhttpd 既不在 80 也不在 8080，拒绝按快照接管', '✘ uhttpd is on neither port 80 nor 8080; refusing takeover from the snapshot'],
	['✘ 旧 HAProxy 实例无法停止（保留状态，不覆盖）', '✘ Cannot stop the old HAProxy instance (state kept, not overwritten)'],
	['✘ HAProxy 配置生成或校验失败', '✘ HAProxy configuration generation or validation failed'],
	['✘ 修改 uhttpd 监听失败', '✘ Failed to change the uhttpd listeners'],
	['✘ uhttpd 重启失败', '✘ uhttpd restart failed'],
	['✘ 写 HAProxy 状态失败', '✘ Failed to write the HAProxy state'],
	['✘ 安装 HAProxy 启动脚本失败', '✘ Failed to install the HAProxy init script'],
	['✘ HAProxy 启动失败', '✘ HAProxy failed to start'],
	['✘ 80 端口健康检查失败（/={0}，/ui/={1}，/version={2}）', '✘ Port 80 health check failed (/={0}, /ui/={1}, /version={2})'],
	['✘ 自有 HAProxy 无法停止，保持原样', '✘ Cannot stop the suite-owned HAProxy instance; leaving it unchanged'],
	['✘ 80 端口未恢复 —— 已把 MTUN-XD HAProxy 拉回；快照保留在 {0}，修复后请重新执行 off', '✘ Port 80 did not recover — MTUN-XD HAProxy has been brought back; snapshot kept at {0}, run off again after fixing the issue'],
	['✘ 80 端口未恢复，uhttpd 也回不到安装前；快照保留在 {0}，请先修复 uhttpd 后执行 off', '✘ Port 80 did not recover and uhttpd cannot return to its pre-install state; snapshot kept at {0}, fix uhttpd first and then run off'],
	['✘ 80 端口有监听但不是 uhttpd（它自己的配置里没有 80）—— 保留快照 {0}，请检查后重试', '✘ Port 80 is listening but not via uhttpd (its own configuration has no port 80) — snapshot kept at {0}, check and retry'],
	['✘ 无法确认 80 已由 uhttpd 接管 —— 保留快照 {0}，请检查后重试', '✘ Cannot confirm that uhttpd has taken over port 80 — snapshot kept at {0}, check and retry'],
	['用法: mihomo-haproxy.sh install [ip:port] | off | status', 'Usage: mihomo-haproxy.sh install [ip:port] | off | status']
];

// 占位值里常见的中文片段（如 EXPOSE_ERR、status 的默认值）。整句规则之后补翻。
var PHRASES = [
	// 组合值：setup 的 EXPOSE_ERR / 校验摘要缺省值
	['配置校验未通过', 'config validation failed'],
	['内核 API 未应答', 'core API is not responding'],
	['nginx 适配失败', 'nginx adaptation failed'],
	['HAProxy 分流失败', 'HAProxy routing failed'],
	['uhttpd 不带原始流代理', 'uhttpd lacks raw stream proxy support'],
	['没有 uhttpd / nginx', 'no uhttpd or nginx'],
	['原因见 /tmp/mtun-xd.log', 'see /tmp/mtun-xd.log'],
	// 安装器旧单包冲突提示的后缀（动态命令名之前 / 之后）
	['；如提示文件冲突，请先执行 ', '; if a file conflict is reported, run '],
	[' 后重试', ' first and retry'],
	// 状态 / 缺省值
	['已安装，但版本号无法读取', 'installed (version unavailable)'],
	['未安装', 'not installed'],
	['已安装', 'installed'],
	['已就绪', 'ready'],
	['未就绪', 'not ready'],
	['原版本', 'previous version'],
	['无响应', 'no response'],
	['无备份', 'no backup'],
	['无文件', 'no file'],
	['未知', 'unknown'],
	['读不到', 'unreadable'],
	// 组件名（need_kb 的 $3 等）；排在状态短语之后，避免「未安装」被拆成「未Install」
	['配置工具', 'Config tool'],
	['运行组件', 'Runtime components'],
	['核心', 'Core'],
	['面板', 'Dashboard'],
	['安装', 'Install']
];

// 英文语境里残留的中文缺省值（只出现在已翻译句子的占位值位置）。
var POST = [
	['checksum 无', 'checksum none'],
	['official 无', 'official none'],
	['actual 无', 'actual none']
];

// 组合值里残留的全角标点统一成英文标点（只作用于英文显示，不动原始日志）。
var PUNCT = [
	[/：/g, ': '],
	[/，/g, ', '],
	[/、/g, ', '],
	[/；/g, '; '],
	[/！/g, '!'],
	[/？/g, '?'],
	[/（/g, ' ('],
	[/）/g, ')'],
	[/／/g, ' / '],
	[/。/g, '.'],
	[/——/g, ' — '],
	[/「/g, '"'],
	[/」/g, '"']
];

var BRAND_RE = /(^|[^A-Za-z0-9_./-])MTUN-XD(?![A-Za-z0-9_./-])/g;

function escapeRe(s) {
	return String(s).replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
}

function compile(raw) {
	var out = [], i, j, parts, re, caps;
	for (i = 0; i < raw.length; i++) {
		parts = String(raw[i][0]).split(/\{(\d+)\}/);
		re = '^';
		caps = 0;
		for (j = 0; j < parts.length; j++) {
			if (j % 2 === 0) re += escapeRe(parts[j]);
			else { re += '(.*?)'; caps += 1; }
		}
		re += '$';
		out.push({ re: new RegExp(re), caps: caps, tpl: raw[i][1] });
	}
	return out;
}

var RULES = compile(RULES_RAW);

function fill(tpl, values) {
	return String(tpl).replace(/\{(\d+)\}/g, function (m, n) {
		return values[parseInt(n, 10) + 1] == null ? '' : values[parseInt(n, 10) + 1];
	});
}

function cleanup(s) {
	var i;
	for (i = 0; i < PHRASES.length; i++) s = s.split(PHRASES[i][0]).join(PHRASES[i][1]);
	for (i = 0; i < POST.length; i++) s = s.split(POST[i][0]).join(POST[i][1]);
	for (i = 0; i < PUNCT.length; i++) s = s.replace(PUNCT[i][0], PUNCT[i][1]);
	return s;
}

function localizeLine(line, zh) {
	if (zh) return line.replace(BRAND_RE, '$1墨枢云境');
	var lead = /^(\s*(?:\[\d{2}:\d{2}:\d{2}\]\s*)?)/.exec(line)[0];
	var rest = line.slice(lead.length);
	var trail = /\s*$/.exec(rest)[0];
	var core = rest.slice(0, rest.length - trail.length);
	if (core === '') return line;
	// 纯英文 / 数字行原样返回；含全角标点的（如 MTUN-XD：v1.2.6）仍要归一。
	if (!/[\u3000-\u303f\u4e00-\u9fff\uff00-\uffef]/.test(core)) return line;
	var i, m, out = null;
	for (i = 0; i < RULES.length; i++) {
		m = RULES[i].re.exec(core);
		if (m) { out = fill(RULES[i].tpl, m); break; }
	}
	if (out === null) out = core;
	out = cleanup(out);
	return lead + out + trail;
}

function localizeLog(text, zh) {
	var s = String(text == null ? '' : text);
	if (zh) return s.replace(BRAND_RE, '$1墨枢云境');
	if (s.indexOf('\n') === -1) return localizeLine(s, false);
	var lines = s.split('\n');
	for (var i = 0; i < lines.length; i++) lines[i] = localizeLine(lines[i], false);
	return lines.join('\n');
}

return baseclass.extend({
	localizeLog: localizeLog,
	localizeLine: localizeLine
});
