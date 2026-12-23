# 系统架构设计说明（`docs/ARCHITECTURE.md`）

> **当前文档状态**：**已与 v1.0.0 实际代码（`sb-nat.sh`、`tools/*.ps1`、`rules/ai-domains.txt`）对齐**。

---

## 架构总览

本项目采用**“远端单文件自包含管理面板（`sb-nat.sh`）+ 声明式状态编译（`sbn_state.json` -> `config.json`）+ 本地无状态推送辅助（`tools/*.ps1`）”**的轻量化架构。既能通过 Termius SFTP / 剪贴板直接在单台或多台 NAT 服务器上独立运行，也能从本地 Windows 通过内置 OpenSSH 安全推送。

---

## 1. 节点管理（Node Management）

节点分为**入站节点（Inbounds）**与**分流出口节点（Outbounds）**两层独立管理：

### 1.1 入站节点与存量无损接管
- **存储结构**：实际代理监听定义位于 `/usr/local/etc/sing-box/config.json` 的 `.inbounds[]`；客户端连接地址（`host`，如独享 IPv6 或公网 IPv4）、NAT 外部映射端口（`ext_port`）、备注名称及 Reality 公钥等扩展元数据保存在 `/usr/local/etc/sing-box/sbn_state.json` 的 `.inbounds_meta` 中。
- **存量同步（`_sync_existing_inbounds_meta`）**：针对已安装 `0xdabiaoge/singbox-lite` 的服务器，启动时自动扫描 `config.json`、`metadata.json`（提取 Reality `publicKey` / `shortId`）与 `clash.yaml`（提取端口绑定的公网 IPv4/IPv6 地址），不改动、不中断现有入站节点即可在面板中统一展示分享链接或叠加分流规则。
- **增删改查**：支持创建 8 类轻量协议（VLESS-Reality-Vision、Hysteria2、TUIC v5、Shadowsocks/SS2022、AnyTLS、VLESS-WS、Trojan、SOCKS5），支持单独修改客户端连接地址与 NAT 外部映射端口。

### 1.2 分流出口池（`_parse_any_outbound_uri`）
- **通用自动解析**：输入单条或批量分享链接，自动按 URI Scheme 解析为标准 `sing-box` Outbound 对象并分配唯一标签（`out-1`, `out-2`...）：
  - 支持 `ss://`（SIP002 Base64、明文凭据、整串 Base64 及 SS2022）、`vless://`（TCP/WS/gRPC/HTTPUpgrade + TLS/Reality）、`trojan://`、`vmess://`（Base64 JSON）、`hysteria2://` / `hy2://`、`tuic://`、`anytls://`、`socks5://`、`http(s)://`、`host:port:user:pass` 家宽代理格式以及原生 JSON。
- **引用完整性保护**：删除分流出口（或停用 WARP）前，自动检测被多少条分流规则及 `final` 默认出口引用；经用户确认后自动将关联规则安全回退至 `direct`，并在编译器层二次过滤失效出口标签，杜绝因悬空引用导致 `sing-box` 启动崩溃。

---

## 2. SSH 与远程部署层（SSH & Deployment）

提供三种零硬编码凭据的远程部署通道：
1. **Termius SFTP 拖拽执行**：单文件 `sb-nat.sh` 内置 250 条 AI 域名与 CRLF 自愈头，拖入服务器执行后自动注册 `/usr/local/bin/sbn`。
2. **Termius 终端剪贴板自解压粘贴（`tools/copy-termius-payload.ps1`）**：将 `sb-nat.sh` 转为纯 LF 后经 Gzip 压缩并按 76 字符行宽编码为 Base64 自解压命令（规避 Linux PTY 单行 4095 字节规范输入缓冲上限），一键复制至剪贴板粘贴安装。
3. **Windows OpenSSH 推送（`tools/push-to-nat.ps1`）**：封装系统 `scp` / `ssh`，适配 IPv6 方括号转义、NAT 非标 SSH 端口、心跳保活（`ServerAliveInterval=15`）、私钥认证及 `-DryRun` 预演模式，上传至 `/tmp` 后原子移动并执行 `--dry-run check`。

---

## 3. 配置编译与分流管理（Configuration & Split-Routing）

### 3.1 配置文件职责划分
- `/usr/local/etc/sing-box/sbn_state.json`：本面板维护的声明式状态源（DNS 与镜像源设置、入站扩展元数据、出口池、WARP 参数、有序分流规则表）。
- `/usr/local/etc/sing-box/config.json`：由 `_compile_config_to_file` 基于 `sbn_state.json` 与存量 `.inbounds` 合成的 `sing-box 1.12~1.14+` 运行配置。

### 3.2 `sing-box 1.14+` 合规编译规则
- **DNS 与解析器**：统一生成 `typed` DNS 服务器（默认 `local` + `prefer_go: true`）并显式声明 `route.default_domain_resolver`；对使用域名地址的第三方落地出口与 WARP Endpoint 自动补齐 `domain_resolver`，避免自解析死循环或 `1.12+` 校验报错。
- **流量嗅探**：默认在 `route.rules` 首位插入 `{"action": "sniff", "timeout": "300ms"}`，确保客户端直发 IP 时仍可嗅探 TLS SNI / HTTP Host 命中域名分流。
- **有序多规则与排除逻辑编译**：
  - 按用户在面板中编排的 `#1 -> #N` 顺序逐条编译；
  - 同一条规则内若同时包含 `rule_set`、`domain_suffix`、`domain_keyword`、`ip_cidr` 等不同维度，显式包装为 `{"type": "logical", "mode": "or", "rules": [...]}`（避免 `sing-box` 默认跨字段 `AND` 导致漏匹配）；
  - 若包含排除条件（如内置 `Google 服务 (不含 YouTube)` 预设或用户自定义排除域名），显式编译为 `{"type": "logical", "mode": "and", "rules": [正向匹配, 反向匹配(invert: true)]}`；
  - 拦截动作采用 `1.13+` 标准 `{"action": "reject"}`（不再生成已废弃的 `"type": "block"` 出站）。
- **无内核 WARP Endpoint**：编译为根级 `.endpoints`（`type: "wireguard"`, `tag: "warp-out"`, `system: false`），在分流规则中直接作为 `outbound: "warp-out"` 引用。

### 3.3 原子写入、备份与自动回滚（`_apply_state_transaction`）
1. 在临时文件中编译候选 `config.json`；
2. 调用 `_preflight_check_config` 执行 `sing-box check`（若当前系统服务加载了 `relay.json`，自动执行 `-c candidate.json -c relay.json` 联合校验），预检失败立即中止并保留现场；
3. 在 `/usr/local/etc/sing-box/backups/` 下生成带时间戳快照（自动轮转保留最近 10 份，并永久保留首次接管前的 `initial-before-sbn-*` 快照）；
4. 同目录 `mktemp` + `chmod 600` + `mv -f` 原子替换 `sbn_state.json` 与 `config.json`；
5. 重启服务并校验存活状态；若重启失败，自动还原刚创建的快照并恢复原服务运行。

---

## 4. 服务管理（Service Management）

- 自动识别 `systemd`（`/etc/systemd/system/sing-box.service`）、`OpenRC`（`/etc/init.d/sing-box`）与无 init 容器后台 `direct` 模式（`/run/singboxlite/sing-box.pid`）。
- 根据物理内存与 cgroup 限额动态计算 `GOMEMLIMIT`（128MB 容器档自动收紧至 `40MiB`），降低小内存 NAT VPS OOM 风险。
- **零干扰连通性实测（`_test_outbound_connectivity`）**：测试分流出口或 WARP 时，不修改现网服务，而是在 `127.0.0.1` 随机空闲端口临时启动独立 `sing-box` 进程并通过 `curl -x socks5h://...` 访问 `cloudflare.com/cdn-cgi/trace`，测完即销毁。

---

## 5. 安全机制（Security Mechanisms）

- **最小文件权限**：全程 `umask 077`，配置目录 `700`，状态与私钥/配置/快照文件强制 `600`。
- **防 SSH 失联硬拦截（`_detect_ssh_ports` / `_is_port_in_use`）**：自动读取当前 `$SSH_CONNECTION` 会话端口及 `/etc/ssh/sshd_config`（含 `sshd_config.d/*.conf`）所有监听端口，严禁入站节点绑定至当前 SSH 端口。
- **终端脱敏展示（`_mask_addr`）**：出口列表与连通性测试中的公网 IPv4、IPv6 与域名默认脱敏显示（可在子菜单按需临时切换查看），仓库内 `.gitignore` 严格隔离所有真实凭据与状态文件。
- **高危操作确认**：清空规则、删除被引用出口、快照回滚与卸载核心均设有显式交互确认（卸载默认推荐“仅移除面板扩展并保留运行中节点”）。

---

## 6. 异常处理（Exception & Fault Handling）

- **并发互斥锁（`_with_lock`）**：使用与 `singbox-lite` 共用的 `.singboxlite.lock` 及兼容 BusyBox 的非阻塞轮询 `flock -n`（25s 超时），防止多终端并发改写损坏 JSON。
- **网络与外部 API 容错**：所有 `curl` 请求均设显式 `--max-time`（IP 探测 3s、连通实测 8s、WARP 注册 12s、核心下载 120s）；远程 `sing-geosite` `.srs` 默认走支持 IPv4+IPv6 双栈的 jsDelivr CDN 并开启 `experimental.cache_file` 本地持久化缓存，同时在 `Google / YouTube` 预设中内嵌核心域名后缀兜底。
- **CRLF 粘贴自愈**：`sb-nat.sh` 头部自动检测 `\r` 字节并在执行前原地修复，防止跨 Windows/Linux 复制粘贴引发语法报错。
