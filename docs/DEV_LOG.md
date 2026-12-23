# 开发进度记录（`docs/DEV_LOG.md`）

> **维护要求**：每次完成相对独立的开发任务后，按时间顺序追加一条完整记录，如实反映变更内容、技术决策、验证结果与遗留问题。**严禁在日志中记录任何真实 IP、开放端口、密码、私钥、UUID 或真实节点链接等敏感信息。**

---

## 2026-12-23（第三次开发）— 完成仓库整理、文档校准与 GitHub `v1.0.0` 完整推送发布

### 1. 本次完成了什么
- 对工作区全部 12 个文件进行了接手核查、敏感信息扫描与编码换行符复验（确认 `sb-nat.sh` 与 `rules/ai-domains.txt` 均为 UTF-8 无 BOM + 纯 LF，且内置 250 条 AI 域名与独立文件逐行完全一致）。
- 对齐了文档与实际代码的细微文案差异（补齐 `docs/HANDOFF.md` CLI 子命令中的 `update`/`help`、对齐 `README.md` 主菜单 `[9]` 预览文本、更新 `AGENTS.md` 中的 Git 状态说明）。
- 初始化本地 Git 仓库并关联远端 `https://github.com/icecream-suki/singbox-nat.git`，将完整 `v1.0.0` 代码树提交并推送到 GitHub `main` 分支（`sb-nat.sh` 标记为 `100755` 可执行模式），使一键安装指令与 `sbn update` 在线更新链路正式生效。

### 2. 修改或新增了哪些文件
- 更新 `README.md`、`AGENTS.md`、`docs/HANDOFF.md`、`docs/DEV_LOG.md`
- 初始化本地 `.git` 版本库并同步推送全部仓库文件至 GitHub `main` 分支

### 3. 为什么这样修改，涉及哪些关键技术决策
- **保持核心脚本零改动、仅做文档精确对齐**：`sb-nat.sh` 已通过 `sing-box v1.14.7` 与 `jq` 编译校验，发布阶段不对其做非必要重构；在 Git 树中为 `sb-nat.sh` 设置 `100755` 权限位并保持纯 LF，确保从 GitHub 克隆或通过 Raw/jsDelivr 拉取均可直接在 Linux 上运行。

### 4. 测试了什么，测试结果如何
- **敏感信息与换行符复验**：全库正则扫描 IPv4/IPv6、URI 与邮箱，确认无任何真实服务器地址或凭据；`sb-nat.sh` 与 `rules/ai-domains.txt` 校验 `0` 个 `\r` 字节。
- **远端 GitHub `main` 分支校验**：确认 GitHub 仓库文件树、提交历史及本地 `git status` 干净同步。

### 5. 目前还有哪些问题
1. 待在真实 Linux NAT / 双栈 VPS 环境中通过一键安装命令做线上实测并收集运行反馈。

### 6. 下一步应该从哪里继续
1. 在目标服务器上运行 `README.md` 中的一键安装指令或 `sbn update`，验证多出口导入、`Google(排除YouTube)+AI` 分流及 WARP 注册流程。

---

## 2026-12-23（第二次开发）— 完成轻量化节点、多出口分流与 WARP 管理脚本 `sb-nat.sh` v1.0.0

### 1. 本次完成了什么
- 调研并拆解了 `0xdabiaoge/singbox-lite`（v37）与 `fscarmen/sing-box` 的配置结构、状态锁、服务托管与 WARP Endpoint 实现细节。
- 从零编写了单文件自包含的 Linux 端轻量化管理脚本 `sb-nat.sh`（快捷命令 `sbn`），涵盖：
  - 9 项精简整洁 TUI 主面板 + 非交互 CLI 子命令（含 `--dry-run`）；
  - 无损识别并保留存量 `singbox-lite` 入站节点（兼容 `-c config.json -c relay.json` 双配置加载模式）；
  - 8 类入站节点创建/查看/修改/删除（适配 IPv4/IPv6 双栈选择、NAT 外部映射端口与防占用当前 SSH 端口保护）；
  - 9 类协议分流出口通用链接导入（`ss` / `vless` / `trojan` / `vmess` / `hy2` / `tuic` / `anytls` / `socks5` / `http(s)` / JSON）、多出口自由选择与临时通道连通性/落地地区（LOC）实测；
  - 有序多规则流量分流引擎（支持手动粘贴、本地 `.txt` 导入、URL 拉取、内置 `Google(自动排除YouTube)` 与 `内置250条AI域名` 预设、排除域名、调整优先级、切换目标出口与默认兜底出口）；
  - 无内核纯用户态 Cloudflare WARP 模块（一键自动注册、手动导入、切换双栈/IPv4/IPv6 Endpoint 与连通测试）。
- 整理了去重排序后的 250 条公开 AI 分流域名清单 `rules/ai-domains.txt`（同时内嵌至 `sb-nat.sh` 以支持单文件直接部署）。
- 编写了面向 Termius 与本地 Windows OpenSSH 的辅助部署脚本 `tools/copy-termius-payload.ps1`、`tools/push-to-nat.ps1` 以及使用文档 `README.md`、`.gitignore`、`.gitattributes`。

### 2. 修改或新增了哪些文件
- 新增 `.gitignore`、`.gitattributes`
- 新增 `sb-nat.sh`
- 新增 `rules/ai-domains.txt`
- 新增 `tools/push-to-nat.ps1`、`tools/copy-termius-payload.ps1`
- 新增 `README.md`
- 同步更新 `AGENTS.md`、`docs/ARCHITECTURE.md`、`docs/DEV_LOG.md`、`docs/HANDOFF.md`

### 3. 为什么这样修改，涉及哪些关键技术决策
- **为何采用单文件自包含 + 声明式 `sbn_state.json` 编译架构**：用户通过 Termius 直连 NAT 服务器，单文件 `sb-nat.sh`（内置 250 条 AI 域名与核心预设）无论是 SFTP 拖拽还是剪贴板粘贴都只需一步到位；用独立的 `sbn_state.json` 保存出口池与分流规则，再通过 `jq` 在保留 `config.json` 原有 `.inbounds` 不变的前提下合成 `.outbounds` / `.endpoints` / `.route`，可确保用户已在运行的存量节点零中断、零丢失。
- **为何使用 `sing-box` `logical` + `invert: true` 实现“Google 去送中但保留 YouTube 直出”**：`sing-geosite` 的 `geosite-google` 天然包含 YouTube 域名；通过编译 `logical (mode: and)` 匹配 `(geosite-google OR 核心Google后缀) AND NOT (geosite-youtube OR 核心YouTube后缀)`，使该规则成为自包含原子规则，YouTube 流量自然落入直出（或后续独立规则），互不干扰。
- **全面对齐 `sing-box 1.12~1.14+` 新版规范**：弃用已移除的 `"type": "block"` 出站（改用路由 `"action": "reject"`），采用纯用户态 WireGuard `endpoints`（`system: false`，无需宿主机 `/dev/net/tun` 即可在 LXC/NAT 容器内启用 WARP），并为所有域名上游显式挂载 `domain_resolver` 与 `route.default_domain_resolver`。
- **修复的一处关键编译器问题**：本地实测提取出的 `jq` 编译器时，捕获并修复了 `$valid_out_tags | index(.outbound)` 中管道切换 `.` 上下文导致数组索引报错的问题（改为预先绑定 `(.outbound // "") as $ro` 后再执行 `index($ro)`）。

### 4. 测试了什么，测试结果如何
- **官方 `sing-box v1.14.7` 核心编译与双文件合并校验**：提取 `sb-nat.sh` 内置的真实 `jq` 编译器与存量同步器，结合模拟存量双入站配置、多出口（SS + SOCKS5）、WARP Endpoint、Google(排除YouTube) 预设、250 条 AI 域名规则、拦截规则及失效出口自动剔除用例生成配置，运行 `sing-box v1.14.7 check -c compiled.json -c relay.json`，退出码为 `0`（零警告通过）。
- **部署工具与编码校验**：`tools/push-to-nat.ps1` 与 `tools/copy-termius-payload.ps1` 通过 PowerShell AST 语法检查与 `-DryRun` 验证；Termius 自解压载荷经 Gzip+Base64 解码还原后与原 `sb-nat.sh` SHA-256 完全一致；`sb-nat.sh` 校验为纯 UTF-8 无 BOM + 纯 LF（0 个 `\r` 字节）。
- **敏感信息红线扫描**：扫描仓库内全部文件，确认 0 处包含用户的真实服务器 IPv6、开放端口、落地节点域名或密钥。

### 5. 目前还有哪些问题
1. 本地 `sing-box v1.14.7` 语法与编译验证已全部通过，后续可在更多不同虚拟化架构（KVM / LXC / Alpine OpenRC）的真实 NAT 环境中持续收集线上运行反馈。

### 6. 下一步应该从哪里继续
1. 根据线上实际使用反馈微调交互提示或边界兼容细节。
2. 若后续需要“按不同入站节点分别指定不同分流策略”或“订阅链接批量更新分流出口”，可在 `sbn_state.json` 的 `routing.rules[]` 中扩展可选 `inbounds` 过滤字段。

---

## 2026-12-23（首次开发）— 项目初始化与跨 AI 协作文档体系建立

### 1. 本次完成了什么
- 检查了项目工作目录的初始空状态与本地宿主机开发工具链环境。
- 建立了 `AGENTS.md`、`docs/ARCHITECTURE.md`、`docs/DEV_LOG.md`、`docs/HANDOFF.md` 跨 AI 交接文档基线。
