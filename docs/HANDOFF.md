# 当前状态交接文档（`docs/HANDOFF.md`）

> **致接手的 AI 助手（如 Codex 等）**：
> 请配合根目录 `AGENTS.md`（以及涉及模块细节时的 `docs/ARCHITECTURE.md`）阅读本文档。本文档始终反映项目**最新真实进度**。完成新的独立开发任务后，**必须更新本文档**。

- **最后更新时间**：2026-12-23
- **当前所处阶段**：**阶段 1 完成（v1.0.0 已推送发布至 GitHub `icecream-suki/singbox-nat`）— `sb-nat.sh` 核心脚本、在线自更新、MIT 许可证与部署工具已上线 `main` 分支并与本地 Git 仓库同步**

---

## 1. 当前代码实际实现到了哪里

仓库已完成全部核心脚本与配套工具落地：
- **`sb-nat.sh`**：单文件自包含的 Linux `sing-box` 轻量化管理面板脚本（注册快捷命令 `sbn`，兼容 `systemd` / `OpenRC` / `direct`），已完整实现：
  - 9 项整洁分组 TUI 主面板 + 非交互 CLI 子命令（`status`, `list-outbounds`, `list-rules`, `import-outbound`, `preset-google-ai`, `add-rule-file`, `set-final`, `warp-register`, `test-outbound`, `update`, `check`, `help`, `--dry-run`）；
  - 存量 `0xdabiaoge/singbox-lite` 入站节点自动备份、元数据同步与无损保留；
  - 8 类入站协议（VLESS-Reality-Vision / Hysteria2 / TUIC v5 / SS & SS2022 / AnyTLS / VLESS-WS / Trojan / SOCKS5）增删改查、分享链接生成与防占用 SSH 端口保护；
  - 9 类协议分流出口通用链接自动识别导入（`ss://`, `vless://`, `trojan://`, `vmess://`, `hy2://`, `tuic://`, `anytls://`, `socks5://`, `http(s)://`, `host:port:user:pass`, 原生 JSON）、多出口自由选择与本地临时通道连通性/落地地区（LOC）探测；
  - 有序多规则流量分流中心（支持多条自定义域名/文件/URL/预设规则按序匹配、一键 `Google(自动排除YouTube) + 内置250条AI域名` 向导、单条规则出口切换、域名增删、优先级调整、启用/暂停及默认兜底出口切换）；
  - 无内核纯用户态 Cloudflare WARP 出站模块（`endpoints` WireGuard `system: false`，支持一键注册、手动导入、切换双栈/IPv4/IPv6 Endpoint 与连通测试）；
  - 事务快照备份（保留最近 10 份 + 首次接管前初始快照）、`sing-box check` 预检与重启失败自动回滚。
- **`rules/ai-domains.txt`**：归一化去重后的 250 条公开 AI 服务分流域名清单（已同步内嵌于 `sb-nat.sh`）。
- **`tools/copy-termius-payload.ps1` & `tools/push-to-nat.ps1`**：面向 Termius 终端的一键剪贴板自解压粘贴命令生成器与基于内置 OpenSSH 的推送脚本（支持 IPv6、非标端口与 `-DryRun`）。
- **`README.md`、`.gitignore`、`.gitattributes`**：完整实操指南、敏感文件隔离与强制 LF 换行保护。

---

## 2. 最近一次开发具体做了什么

- **2026-12-23（发布同步）**：完成全库敏感信息复核、换行符（UTF-8 无 BOM + 纯 LF）检查与文档细节对齐，初始化本地 Git 仓库并将 `v1.0.0` 完整文件树推送至 GitHub 公开仓库 `icecream-suki/singbox-nat` 的 `main` 分支，使 README 一键安装命令（GitHub Raw / jsDelivr CDN）与 `sbn update` 在线热更新正式可用。
- **2026-12-23（核心实现）**：完成了 `sb-nat.sh` v1.0.0、`rules/ai-domains.txt`、`tools/*.ps1` 与 `README.md` 开发，并使用 `jq 1.7.1` + 官方 `sing-box v1.14.7` 核心完成了全链路配置编译与语法实测。

---

## 3. 功能状态与验证矩阵

> 严格区分：**已完成** / **正在进行** / **仅有计划（未实现）**，以及 **本地已验证** / **待真机验证**。

| 模块 / 事项 | 当前状态 | 验证状态 | 说明 |
| :--- | :--- | :--- | :--- |
| 整洁 TUI 主面板与 CLI `--dry-run` 接口 (`sb-nat.sh`) | **已完成** | **本地已验证** | 纯 LF 换行、Bash 词法块平衡与 240+ 处 `jq` 表达式检查 |
| 存量 `singbox-lite` 节点无损识别与双配置兼容 | **已完成** | **本地已验证** | `sing-box v1.14.7 check -c config.json -c relay.json` 实测通过 |
| 8 类入站节点创建/查看/修改/删除与防 SSH 端口误占 | **已完成** | **本地已验证** | Schema 与自签证书 (`sing-box generate tls-keypair`) 已校验，待真机交互测试 |
| 9 类协议第三方分流出口自动解析导入与多出口选择 | **已完成** | **本地已验证** | 生成的各协议 Outbound 均通过 `sing-box v1.14.7 check` |
| 有序多规则分流引擎 + `Google(排除YouTube)` + `250条AI域名` | **已完成** | **本地已验证** | 嵌套 `logical` (`and` + `invert: true`) 编译产物已通过 `sing-box 1.14.7` 校验 |
| 无内核纯用户态 Cloudflare WARP (`endpoints`) | **已完成** | **本地已验证** | WireGuard Endpoint Schema 已通过 `1.14.7` 校验；在线 API 注册待真机测试 |
| Termius 剪贴板载荷与 OpenSSH `-DryRun` 推送工具 | **已完成** | **本地已验证** | AST 解析、`-DryRun` 输出与 Gzip+Base64 解压 SHA-256 往返一致 |
| 远程 Linux NAT 多环境线上回归验证 | **持续进行** | **待真机验证** | 本地编译与 Schema 已验证，待线上实测反馈 |
| 按不同入站端口绑定不同分流规则 / 出口订阅自动更新 | **仅有计划** | 未验证 | 作为后续可选增强项，当前尚未编码 |

---

## 4. 当前最重要的待办事项

1. **[P0] 跟进真机部署与分流验证反馈**：
   - 若不同 Linux 发行版 / 容器环境中遇到特殊命令差异、`relay.json` 旧版冲突或 Cloudflare WARP 注册限流，按报错日志精准修复并推送到 GitHub `main` 分支（用户可直接通过 `sbn update` 在线热更新）。

---

## 5. 下一步最推荐执行的具体任务

> **推荐任务**：收集实际运行 `sbn` 导入多协议落地出口并启用 `Google(排除YouTube) + AI(250域名)` / `WARP` 分流后的线上反馈；若有新功能需求（如按指定入站 tag 分流、订阅批量导入出口或端口转发模块），在 `sb-nat.sh` 对应模块上增量迭代。

---

## 6. 继续开发时需要注意的事项

1. **严守敏感信息红线**：**绝不允许**将任何真实服务器 IP（IPv4/IPv6）、开放端口、密码、私钥、UUID 或真实落地节点分享链接写入任何脚本、示例、注释、文档或 Git 提交历史中！
2. **保持 `sb-nat.sh` 纯 LF 换行符**：在当前 Windows PowerShell 5.1 环境下每次编辑 `sb-nat.sh` 或 `rules/ai-domains.txt` 后，必须确保文件为 UTF-8 无 BOM + 纯 LF（`\n`，无 `\r`）。
3. **`sing-box 1.14+` Schema 约束**：不要回退使用已移除的 `"type": "block"` 出站（须用路由 `"action": "reject"`）或旧式无 `type` 的 DNS `address` 字段；所有带域名的出站/Endpoint 需保留 `domain_resolver` 或 `route.default_domain_resolver`。
