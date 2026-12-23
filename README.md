# singbox-nat (`sbn`) — 轻量化节点、多出口分流与 WARP 管理面板

[![sing-box](https://img.shields.io/badge/sing--box-1.12%20~%201.14%2B-00ADD8?logo=go&logoColor=white)](https://github.com/SagerNet/sing-box)
[![Platform](https://img.shields.io/badge/Linux-systemd%20%7C%20OpenRC%20%7C%20Container-FCC624?logo=linux&logoColor=black)](#系统兼容)
[![Stack](https://img.shields.io/badge/Network-IPv4%20%2F%20IPv6%20%2F%20NAT-2EA44F)](#核心特性)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](./LICENSE)

面向 **NAT VPS / 双栈线路机 / 普通 VPS** 的单文件轻量化 `sing-box` 管理脚本。

针对线路机常见的痛点——例如 **IPv6 优质入口 + IPv4 出口被 Google 送中**、需要将 **Google（排除 YouTube）** 或 **AI 服务 / 流媒体** 定向分流至一个或多个外部落地节点（家宽 SS / VLESS / HY2 / SOCKS5 等）或 **Cloudflare WARP**，而其余流量（如 YouTube 视频）保持本机高速直出——提供开箱即用、面板整洁、带自动回滚保护的一站式管理体验。

> 同时支持**无损兼容接管 [0xdabiaoge/singbox-lite](https://github.com/0xdabiaoge/singbox-lite) 存量入站节点**：首次运行自动备份并保留现有 `config.json` 入站节点不断连，无需客户端重新导入订阅即可直接叠加多出口分流与 WARP。

---

## 一键安装与启动

需要 `root` 权限。支持 IPv4、纯 IPv6 及双栈服务器（内置 GitHub Raw 与 jsDelivr 双栈 CDN 自动回退）：

```bash
(curl -fsSL https://raw.githubusercontent.com/icecream-suki/singbox-nat/main/sb-nat.sh -o /usr/local/bin/sbn || curl -fsSL https://testingcf.jsdelivr.net/gh/icecream-suki/singbox-nat@main/sb-nat.sh -o /usr/local/bin/sbn) && chmod +x /usr/local/bin/sbn && sbn
```

安装后随时在终端输入以下命令即可打开面板：

```bash
sbn
```

---

## 面板预览

```text
   ____  _             ____              _   _    _  _____ 
  / ___|(_)_ __   __ _| __ )  _____  __ | \ | |  / \|_   _|
  \___ \| | '_ \ / _` |  _ \ / _ \ \/ / |  \| | / _ \ | |  
   ___) | | | | | (_| | |_) | (_) >  <  | |\  |/ ___ \| |  
  |____/|_|_| |_|\__, |____/ \___/_/\_\ |_| \_/_/   \_\_|  
                 |___/       Lightweight Route & WARP Panel

  ╔═══════════════════════════════════════════════════════════╗
  ║         sing-box 轻量节点与分流管理面板  v1.0.0          ║
  ╚═══════════════════════════════════════════════════════════╝
  系统环境 : Debian GNU/Linux 12 (systemd)
  核心状态 : sing-box v1.14.7 ● 运行中   |   快捷命令: sbn
  节点概览 : 入站 2 个  |  分流出口 2 个  |  WARP: ● 已启用
  分流策略 : 2/2 条规则生效  |  默认兜底: direct (本机直出)
  ─────────────────────────────────────────────────────────────
  【入站节点】
    [1] 添加入站节点              [2] 查看节点与分享链接
    [3] 修改 / 删除入站节点

  【分流与 WARP】
    [4] 分流出口管理 (导入 SS/VLESS/HY2/Trojan/VMess/SOCKS5 等多出口)
    [5] 分流规则管理 (多条自定义域名分流 / Google去送中 / AI分流)
    [6] Cloudflare WARP 管理 (一键注册 / IPv4&IPv6端点 / 连通测试)

  【服务与系统】
    [7] 服务控制 (启动 / 重启 / 停止 / 状态 / 日志)
    [8] DNS 策略 / 规则镜像源 / 配置预检与备份回滚
    [9] 核心安装更新 / 存量节点同步 / 快捷命令与卸载
  ─────────────────────────────────────────────────────────────
    [0] 退出面板
```

---

## 核心特性

1. **多协议分流出口池（粘贴即用，多出口自由选择）**
   - 直接粘贴单条或多条分享链接即可自动识别协议导入为分流出口，不限于 Shadowsocks：
     - 支持 `ss://`（经典 AEAD 与 SS2022）、`vless://`（Reality / TLS / WS / gRPC / HTTPUpgrade）、`trojan://`、`vmess://`、`hysteria2://` / `hy2://`、`tuic://`、`anytls://`、`socks5://`、`http(s)://`、`host:port:user:pass` 家宽静态代理格式及原生 JSON。
   - 内置**零干扰连通性实测**：在 `127.0.0.1` 随机空闲端口拉起临时测试实例探测往返耗时、脱敏落地 IP 与识别国家地区（`LOC`），不改动运行中的现网服务。
2. **有序多规则分流引擎（`#1 -> #2 -> ... -> 默认兜底`）**
   - 支持按优先级顺序自由添加多条规则（“1. 以下域名走 A 节点、2. 以下域名走 B 节点……”），随时切换单条规则目标出口、增删域名、调整匹配顺序或启用/暂停。
   - 支持 **手动粘贴多行域名/关键词/IP段**、**读取本地 `.txt` 文件**、**拉取远程 URL 列表** 及 **内置场景预设**：
     - ⭐ **`Google 服务 (自动排除 YouTube)`**：底层编译为 `sing-box` 原生 `logical` (`and` + `invert: true`) 规则，精准将 Google 搜索/学术/账号流量送往干净出口解除送中，同时让 YouTube 视频流量保持本机直出跑满带宽。
     - ⭐ **`AI 全家桶域名合集 (内置 250 条)`**：脚本单文件内置 250 条主流 AI 服务域名（OpenAI / ChatGPT / Claude / Gemini / AI Studio / NotebookLM / Antigravity / Cursor / Windsurf / Copilot / Perplexity / Grok 等，同步维护于 [`rules/ai-domains.txt`](./rules/ai-domains.txt)），免传文件一键启用。
3. **无内核纯用户态 Cloudflare WARP**
   - 基于 `sing-box 1.12+` 原生 `endpoints` (`type: "wireguard"`, `system: false`) 与 `sing-box generate wg-keypair`，**无需宿主机内核 WireGuard 模块或 `/dev/net/tun` 权限**，在无特权 LXC / Docker / NAT 容器中均可直接启用。
   - 支持一键自动申请免费账户、手动导入 WARP+ 参数、切换双栈 / IPv4 / IPv6 对端 Endpoint（适合纯 IPv6 或 IPv6 优质线路机器）及自定义 MTU。
4. **轻量齐全的入站节点与 NAT 保护**
   - 支持创建与管理 8 类主流轻量入站协议，自动探测公网 IPv4 / IPv6 供自由选择，支持单独指定 **NAT 外部映射端口**。
   - **防 SSH 失联硬校验**：自动检测当前 `$SSH_CONNECTION` 与 `sshd_config` 端口，严禁入站节点误占 SSH 端口。
5. **事务快照与自动回滚**
   - 每次配置变更前先执行 `sing-box check` 预检（自动兼容 `config.json + relay.json` 组合服务），创建时间戳快照（保留最近 10 份），若服务重启异常自动回滚至上一可用状态。

---

## 支持协议一览

| 方向 | 支持协议 / 格式 |
| :--- | :--- |
| **本机入站节点 (`[1]`)** | `VLESS-TCP-Reality-Vision`、`Hysteria2`（支持 Salamander 混淆）、`TUIC v5`、`Shadowsocks`（AES-128/256-GCM、ChaCha20、SS2022）、`AnyTLS`、`VLESS-WS (+TLS)`、`Trojan-TLS`、`SOCKS5` |
| **分流落地出口 (`[4]`)** | `ss://`（含 SS2022）、`vless://`、`trojan://`、`vmess://`、`hysteria2://` / `hy2://`、`tuic://`、`anytls://`、`socks5://`、`http://` / `https://`、`host:port:user:pass`、原生 `sing-box` Outbound JSON、内置 `warp-out` / `direct` / `reject` |

---

## 三步实战：线路机「Google 去送中（保留 YouTube 直出）+ AI 走落地家宽」

1. **导入落地分流出口**：运行 `sbn` → 选 **`[4] 分流出口管理`** → **`[1] 导入分流出口节点`** → 粘贴你的落地节点链接（如 `ss://...`、`vless://...`、`hy2://...` 或 `socks5://...`），可顺手按 `Y` 实测落地地区（如 `LOC: JP`）。
2. **应用分流规则**：返回主菜单选 **`[5] 分流规则管理`**：
   - **快速配置**：选 **`[2] 快捷向导：一键配置「Google(排除YouTube) + AI(250域名)」分流`**，选中刚导入的出口即可自动生成两条规则并将默认兜底设为 `direct` 直出。
   - **多规则进阶编排**：选 **`[1] 添加一条新分流规则`**，可继续添加任意多条自定义域名 / `.txt` 文件 / 流媒体规则并分别指定不同出口节点或 `WARP`。
3. **（可选）开启 WARP 备用出口**：主菜单选 **`[6] Cloudflare WARP 管理`** → **`[1] 一键自动申请免费 WARP 账号并启用`**，启用后即可在 `[5]` 中随时将任意规则切换至 `warp-out`。

---

## 命令行（非交互 CLI）与辅助工具

除交互式 TUI 面板外，`sbn` 支持完整的命令行子命令与 `--dry-run` 预检：

```bash
sbn status                                           # 查看当前出口池与有序分流规则表
sbn --dry-run check                                  # 仅编译并执行 sing-box check 预检，不落盘不重启
sbn import-outbound 'ss://...@example.com:10000#JP'  # 命令行导入第三方分流出口
sbn preset-google-ai out-1                           # 一键绑定 Google(排除YouTube)+AI(250域名) 到 out-1
sbn add-rule-file "流媒体分流" /root/media.txt out-1  # 从本地域名 txt 文件创建一条分流规则
sbn warp-register                                    # 自动注册并启用免费 Cloudflare WARP
sbn test-outbound out-1                              # 临时通道实测指定出口连通性与落地地区
sbn update                                           # 从 GitHub 在线更新 sbn 脚本
```

仓库内同时附带了面向 Windows 客户端的免 SFTP / 自动化部署脚本（位于 [`tools/`](./tools/)）：
- `tools/copy-termius-payload.ps1`：将 `sb-nat.sh` 压缩编码为可直接在 Termius 等 SSH 终端粘贴自解压的指令并写入剪贴板。
- `tools/push-to-nat.ps1`：通过 Windows 内置 OpenSSH（`scp`/`ssh`）推送部署脚本（支持 IPv6、非标 SSH 端口与 `-DryRun` 预演）。

---

## 系统兼容与目录结构

- **支持系统**：Debian / Ubuntu（`systemd`）、Alpine Linux（`OpenRC`）、CentOS / Rocky / Fedora（`systemd`）以及无 init 精简容器环境（自动切换 `direct` PID 守护并根据 cgroup 内存上限自动设置 `GOMEMLIMIT`）。
- **核心版本**：官方 `SagerNet/sing-box` `1.12+ / 1.13+ / 1.14+`（完全遵循 `1.14` 新版 `endpoints`、`rule_set`、`action: reject` 与 `default_domain_resolver` 规范）。
- **服务端关键路径**：
  - `/usr/local/bin/sbn`：管理面板快捷命令
  - `/usr/local/bin/sing-box`：`sing-box` 核心程序
  - `/usr/local/etc/sing-box/config.json`：编译生成的运行配置
  - `/usr/local/etc/sing-box/sbn_state.json`：声明式状态文件（出口池、WARP 凭据、有序分流规则与节点元数据）
  - `/usr/local/etc/sing-box/backups/`：自动时间戳配置快照（默认保留最近 10 份，支持一键回滚）

---

## 安全提示与免责声明

- 服务器上的 `/usr/local/etc/sing-box/` 目录包含节点密钥、密码与状态快照（脚本已默认设为 `root` 专享 `700`/`600` 权限），请勿将该目录下的运行时文件上传至公开仓库。
- 本项目仅供个人网络技术学习、跨境科研办公路由优化与合法授权的服务器运维管理使用，请遵守所在地区法律法规与服务器提供商的服务条款。

## License

[MIT License](./LICENSE)
