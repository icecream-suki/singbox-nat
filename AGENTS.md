# AGENTS.md — 项目上下文与跨 AI 协作指南

> **致所有接手本项目的 AI 编程助手（Antigravity / Codex / Claude Code / Cursor 等）：**
> 开始任何代码修改前，请务必**同时阅读本文件与 `docs/HANDOFF.md`**；若涉及核心模块设计或修改，请一并阅读 `docs/ARCHITECTURE.md`。所有文档与状态描述必须**严格以仓库内实际代码为准**，严禁将计划中的功能描述为已实现。

---

## 1. 项目目标、用途与核心功能

- **项目定位**：面向 Linux NAT VPS / 双栈线路机 / 普通 VPS 的 **sing-box 轻量化节点、多出口分流与 WARP 管理脚本**（辅以 Windows 本地 OpenSSH / Termius 部署工具）。
- **核心解决痛点**：在保持类似 `0xdabiaoge/singbox-lite` 简洁交互与事务可靠性的基础上，去除双核心冗余膨胀，解决线路机（如 IPv6 入口 + IPv4 出口被 Google 送中）需要将特定流量（如 Google 不含 YouTube、AI 服务域名集、流媒体等）按优先级分流至一个或多个外部落地节点（家宽 SS/VLESS/HY2/SOCKS5 等）或 Cloudflare WARP，而其余流量（如 YouTube 视频）保持直出的需求，并支持**无损兼容接管已有 `singbox-lite` 存量入站节点**。
- **核心功能模块**：
  1. **入站节点管理与存量无损接管**：支持 `VLESS-Reality-Vision`、`Hysteria2`、`TUIC v5`、`Shadowsocks/SS2022`、`AnyTLS`、`VLESS-WS`、`Trojan`、`SOCKS5` 入站创建/查看/修改/删除，支持双栈地址选择、NAT 外部映射端口与防占用当前 SSH 端口保护；首次运行自动保留并识别存量 `/usr/local/etc/sing-box/config.json` 入站节点。
  2. **多协议分流出口池**：支持粘贴 `ss://`、`vless://`、`trojan://`、`vmess://`、`hysteria2://`/`hy2://`、`tuic://`、`anytls://`、`socks5://`、`http(s)://`、`host:port:user:pass` 或 JSON 自动识别导入为分流出口，支持多出口并存、自由选择与本地临时通道连通性/落地地区（LOC）实测。
  3. **有序多规则流量分流引擎**：支持按 `#1 -> #N -> 默认兜底` 顺序配置多条分流规则（手动输入域名/关键词/IP段、本地 `.txt` 导入、URL 拉取、内置 `Google(自动排除YouTube)` 与 `内置250条AI域名` 等预设、附加排除域名），底层编译为 `sing-box 1.12~1.14+` 原生 `logical` + `invert` 规则。
  4. **无内核纯用户态 Cloudflare WARP**：基于 `sing-box` 原生 `endpoints` (`type: "wireguard"`, `system: false`) 与 `sing-box generate wg-keypair`，无需内核模块或 `/dev/net/tun` 即可在 LXC/NAT 容器中注册启用，并作为 `warp-out` 参与任意分流规则。
  5. **事务预检、快照备份与自动回滚**：所有变更均经 `sing-box check`（自动兼容 `-c config.json -c relay.json` 组合模式）校验、创建时间戳备份（保留最近 10 份），服务重启失败自动回滚。

---

## 2. 技术栈、开发语言、依赖及运行环境

### 2.1 已落地项目技术栈
- **远程服务器端主脚本（`sb-nat.sh`）**：
  - 语言：**Bash**（强制纯 UTF-8 LF 换行符，内置 CRLF 自愈头），注册快捷命令 `/usr/local/bin/sbn`。
  - 目标核心：**官方 `SagerNet/sing-box` 稳定版（`1.12+ / 1.13+ / 1.14+`，已针对 `v1.14.7` Schema 校验）**。
  - 远端运行环境：Debian / Ubuntu（`systemd`）、Alpine Linux（`OpenRC`）、精简容器环境（`direct` PID 守护）；仅依赖 `curl`、`jq`、`tar`、`gzip`、`ca-certificates`、`flock`（密钥与自签证书均优先调用 `sing-box generate` 原生生成）。
- **本地 Windows 辅助部署脚本（`tools/*.ps1`）**：
  - 语言：**Windows PowerShell 5.1**，调用系统内置 `OpenSSH`（`ssh.exe` / `scp.exe`）或生成面向 **Termius** 终端的 Gzip+Base64 免 SFTP 粘贴安装载荷。

### 2.2 当前开发机（宿主机）实测环境
- **操作系统**：Windows（默认终端 Windows PowerShell 5.1，不支持 `&&`/`||`）
- **已就绪工具**：`OpenSSH_for_Windows_10.4p1`（`ssh.exe`、`scp.exe` 已在 `PATH` 中）、`git`（已初始化本地仓库并关联 GitHub `icecream-suki/singbox-nat`）
- **尚未安装到宿主机 `PATH` 的工具**：`sing-box`、`jq`、`bash`、`go`。

---

## 3. 项目目录结构与核心文件说明

```text
singbox-nat/
├── .gitattributes                   # 强制 *.sh 与 rules/*.txt 保持 LF 换行符
├── .gitignore                       # 严格屏蔽私钥、真实节点配置、备份与运行缓存
├── LICENSE                          # MIT 开源许可证
├── AGENTS.md                        # 跨 AI 协作主入口：全局上下文、架构与开发规范
├── README.md                        # 一键安装指令、部署方式与三步分流实操文档
├── sb-nat.sh                        # [核心主脚本] Linux 端单文件轻量化节点、多出口分流与 WARP 面板 (快捷命令 sbn)
├── rules/
│   └── ai-domains.txt               # 归一化去重后的 250 条公开 AI 服务分流域名清单（已同步内置于 sb-nat.sh）
├── tools/
│   ├── copy-termius-payload.ps1     # 将 sb-nat.sh 压缩为可直接在 SSH 终端粘贴部署的自解压指令并写入剪贴板
│   └── push-to-nat.ps1              # 通过本地 OpenSSH (scp/ssh) 推送安装 sb-nat.sh（支持 IPv6、非标端口与 -DryRun）
└── docs/
    ├── ARCHITECTURE.md              # 核心模块与状态编译架构说明（以实际代码为准）
    ├── DEV_LOG.md                   # 按时间记录的开发变更日志与技术决策
    └── HANDOFF.md                   # 最新进度快照、验证矩阵与交接任务单
```

---

## 4. 整体架构、模块关系与运行逻辑

```text
[Windows 开发端 / Termius]
  ├── Termius SFTP 拖拽 或 tools/copy-termius-payload.ps1 剪贴板一键粘贴
  └── tools/push-to-nat.ps1 (OpenSSH SCP/SSH, 支持 -DryRun)
                      │
                      ▼
[远程 Linux NAT / VPS 服务器: sb-nat.sh (/usr/local/bin/sbn)]
  ├── 交互式整洁 TUI 面板 (9 项分组主菜单) & 非交互 CLI 子命令 (--dry-run / check / status ...)
  ├── 声明式状态库 (/usr/local/etc/sing-box/sbn_state.json)
  │     ├── inbounds_meta (节点连接地址、NAT外部端口、Reality公钥；自动同步存量 singbox-lite 节点)
  │     ├── outbounds[]   (通用 URI 解析器导入的 SS/VLESS/Trojan/VMess/HY2/TUIC/AnyTLS/SOCKS5/HTTP 出口池)
  │     ├── warp          (纯用户态 WireGuard Endpoint 配置与自动注册凭据)
  │     └── routing       (有序分流规则数组 #1..#N + 排除逻辑 + final 默认兜底出口)
  │             │
  │             ▼ (_compile_config_to_file via jq)
  ├── 配置编译器（完整保留 config.json 存量 .inbounds/.ntp，重新合成 .dns/.endpoints/.outbounds/.route）
  │             │
  │             ▼ (_apply_state_transaction 共享锁 + 事务保护)
  └── 备份快照 (backups/) ──► sing-box check 预检 (兼容 relay.json) ──► 原子替换 ──► 重启服务 (失败自动回滚)
```

---

## 5. 已实现的功能及其实现方式

1. **轻量化 TUI 面板与 CLI 双入口（`sb-nat.sh`）**：9 项精简主菜单（入站节点、分流与 WARP、服务与系统三大分区）及 `status` / `import-outbound` / `preset-google-ai` / `add-rule-file` / `warp-register` / `test-outbound` / `update` / `check` / `--dry-run` 命令行接口，支持 GitHub Raw 与 jsDelivr 双栈 CDN 在线自更新。
2. **存量 `singbox-lite` 无损兼容与入站管理**：共享 `.singboxlite.lock` 文件锁；首次运行自动备份并扫描已有 `config.json`、`metadata.json`、`clash.yaml` 中的入站节点；支持 8 类轻量入站协议创建、双栈连接地址与 NAT 外部映射端口编辑、防 SSH 端口误占校验及分享链接输出。
3. **多协议分流出口自动解析与连通实测**：`_parse_any_outbound_uri` 自动识别 9 类分享链接与原生 JSON；`_test_outbound_connectivity` 在 `127.0.0.1` 随机空闲端口拉起临时 `sing-box` 实例请求 `cdn-cgi/trace` 验证延迟、落地 IP（默认脱敏）与国家地区代码。
4. **有序多规则分流与 Google(排除YouTube)+AI 预设**：支持任意多条按序匹配的规则编排、切换出口、增删域名与优先级调整；`Google (不含 YouTube)` 采用 `sing-box` `logical` (`and` + `invert: true`) 同时结合远程 `geosite-google`/`geosite-youtube` SRS（默认双栈 jsDelivr CDN 镜像，可切 GitHub 源）与核心域名后缀；单文件内置 250 条公开 AI 服务域名。
5. **纯用户态 Cloudflare WARP 模块**：调用 `sing-box generate wg-keypair` 与 Cloudflare 官方注册 API 生成 `endpoints` (`type: "wireguard"`, `system: false`)，支持切换双栈 / IPv4 / IPv6 对端 Endpoint 与自定义 MTU。
6. **Termius / Windows 本地部署工具**：提供 `tools/copy-termius-payload.ps1`（生成 76 列宽自解压粘贴指令）与 `tools/push-to-nat.ps1`（支持 `-DryRun` 的 OpenSSH 推送脚本）。

---

## 6. 尚未实现的功能与后续可扩展计划

1. **远端真机多发行版回归验证**：在 Debian / Ubuntu / Alpine Linux 等真实 NAT 容器与双栈 VPS 上持续收集运行反馈并迭代边界兼容性。
2. **可选后续增强（仅规划，未实现）**：
   - 支持订阅链接（Base64 / Clash YAML 订阅 URL）定期批量拉取更新分流出口池；
   - 支持指定特定入站节点（`inbound` 字段）绑定专属分流出口（按不同入口端口走不同分流策略）；
   - 端口转发（nftables / sing-box direct）独立轻量模块（按需添加）。

---

## 7. 已知问题、Bug、技术限制及待解决事项

- **已知技术限制**：
  1. 旧式带 `obfs-local` / `v2ray-plugin` 外部插件参数的 `ss://` 链接在 `sing-box` 中无内置插件支持，解析器会明确提示拒绝（纯 SS 所有主流 AEAD 算法与 SS2022 均正常支持）。
  2. Cloudflare 官方免费 WARP 注册接口（`api.cloudflareclient.com`）在部分共享出口极度拥挤的 NAT IPv4 上偶发 HTTP 429 限流；脚本已提供“手动导入已有 WARP 参数”与“切换 IPv6 解析注册/连接”兜底路径。

---

## 8. 开发、调试、测试、构建和部署方法

- **本地终端规范**：宿主机为 Windows PowerShell 5.1，使用 `;` 分隔语句并检查 `$LASTEXITCODE`，禁止对 `.sh` 文件写入 `CRLF`（修改 `sb-nat.sh` 后务必校验无 `\r` 字节）。
- **配置与语法校验**：
  - 在 Linux 服务器上预检（不改写现网配置）：`bash sb-nat.sh --dry-run check`
  - 生成 Termius 剪贴板一键部署命令：`powershell -ExecutionPolicy Bypass -File .\tools\copy-termius-payload.ps1`
  - OpenSSH 推送预演：`.\tools\push-to-nat.ps1 -HostName "203.0.113.10" -Port 22022 -DryRun`

---

## 9. 编码规范与开发约定（强制遵守）

### 9.1 敏感信息与安全红线（最高优先级）
- **严禁入库/入文档**：绝不允许将用户真实服务器 IP（含 IPv4/IPv6）、真实开放端口、密码、SSH 私钥、节点 UUID、Reality 私钥、真实落地节点分享链接或域名写入代码硬编码、注释、测试用例、项目文档（包括 `DEV_LOG.md` 与 `HANDOFF.md`）或 Git 历史。
- **防失联底线**：任何入站端口分配或修改操作必须经过 `_is_ssh_port` 校验，禁止占用当前 SSH 会话或 `sshd_config` 监听端口。

### 9.2 跨 AI 文档同步机制
- 每次完成一个相对独立的开发任务后，**必须同步更新** `docs/HANDOFF.md` 与 `docs/DEV_LOG.md`；若涉及架构、目录、依赖或核心逻辑变更，同步更新 `AGENTS.md` 与 `docs/ARCHITECTURE.md`。
