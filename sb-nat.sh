#!/usr/bin/env bash
# ==============================================================================
# sb-nat.sh — sing-box 轻量化节点、多出口分流与 WARP 管理脚本
# 适用场景：NAT VPS / 双栈线路机 (如 IPv6 入口 + 落地家宽 / WARP 分流去送中) / 普通 VPS
# 兼容环境：Debian / Ubuntu (systemd), Alpine (OpenRC), 容器精简环境 (direct)
# 核心要求：sing-box 1.12+ / 1.13+ / 1.14+ (兼容接管已有 singbox-lite 存量入站节点)
# ==============================================================================

# 自愈修复：若因在 Windows 下编辑/粘贴混入 CRLF (\r)，自动清理并重新执行
if grep -q $'\r' "$0" 2>/dev/null; then
    if sed -i 's/\r$//' "$0" 2>/dev/null; then
        exec bash "$0" "$@"
    else
        tr -d '\r' < "$0" > "${0}.lf" && mv -f "${0}.lf" "$0" && chmod +x "$0"
        exec bash "$0" "$@"
    fi
fi

export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin${PATH:+:$PATH}"
export LC_ALL=C.UTF-8 2>/dev/null || export LC_ALL=C
umask 077

# --- 全局常量与路径（兼容已有 /usr/local/etc/sing-box 目录与共享锁） ---
SCRIPT_VERSION="1.0.0"
GITHUB_REPO="icecream-suki/singbox-nat"
SCRIPT_RAW_URL="https://raw.githubusercontent.com/${GITHUB_REPO}/main/sb-nat.sh"
SCRIPT_CDN_URL="https://testingcf.jsdelivr.net/gh/${GITHUB_REPO}@main/sb-nat.sh"
SINGBOX_BIN="${SBN_SINGBOX_BIN:-/usr/local/bin/sing-box}"
SINGBOX_DIR="${SBN_DIR:-/usr/local/etc/sing-box}"
CONFIG_FILE="${SINGBOX_DIR}/config.json"
RELAY_CONFIG_FILE="${SINGBOX_DIR}/relay.json"
LEGACY_METADATA_FILE="${SINGBOX_DIR}/metadata.json"
LEGACY_CLASH_FILE="${SINGBOX_DIR}/clash.yaml"
STATE_FILE="${SINGBOX_DIR}/sbn_state.json"
BACKUP_DIR="${SINGBOX_DIR}/backups"
CACHE_DB_FILE="${SINGBOX_DIR}/cache.db"
LOCK_FILE="${SINGBOX_DIR}/.singboxlite.lock"
RUNTIME_DIR="/run/singboxlite"
PID_FILE="${RUNTIME_DIR}/sing-box.pid"
LOG_FILE="/var/log/sing-box.log"
SHORTCUT_BIN="/usr/local/bin/sbn"
MAX_BACKUPS=10
DRY_RUN="${SBN_DRY_RUN:-0}"

SRS_MIRROR_JSDELIVR="https://testingcf.jsdelivr.net/gh/SagerNet/sing-geosite@rule-set"
SRS_MIRROR_GITHUB="https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set"
DEFAULT_REALITY_SNI="www.apple.com"
WARP_DEFAULT_PEER_PUBKEY="bmXOC+F1FxEMF9dyiK2H5/1SUtzH0JuVo51h2wPfgyo="

# --- 终端色彩定义 ---
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
CYAN='\033[0;36m'
BLUE='\033[0;34m'
BOLD='\033[1m'
DIM='\033[2m'
NC='\033[0m'

_info()    { echo -e "  ${CYAN}[信息]${NC} $*" >&2; }
_success() { echo -e "  ${GREEN}[成功]${NC} $*" >&2; }
_warn()    { echo -e "  ${YELLOW}[注意]${NC} $*" >&2; }
_error()   { echo -e "  ${RED}[错误]${NC} $*" >&2; }

_pause() {
    [ -t 0 ] || return 0
    local _ dummy
    echo ""
    read -r -p "  按回车键继续..." dummy
}

_confirm() {
    local prompt="${1:-确认执行此操作?}" default_ans="${2:-N}" ans
    if [ "$default_ans" = "Y" ]; then
        read -r -p "  ${prompt} [Y/n]: " ans
        ans="${ans:-Y}"
    else
        read -r -p "  ${prompt} [y/N]: " ans
        ans="${ans:-N}"
    fi
    [[ "$ans" =~ ^[Yy]([Ee][Ss])?$ ]]
}

_check_root() {
    if [ "${SBN_SKIP_ROOT_CHECK:-0}" = "1" ]; then
        return 0
    fi
    if [ "${EUID:-$(id -u)}" -ne 0 ]; then
        _error "此脚本需要 root 权限运行（请使用 sudo bash $0 或切换至 root 用户）。"
        exit 1
    fi
}

# --- 内置 250 条 AI 服务分流域名集（支持单文件离线开箱即用） ---
_builtin_ai_domains() {
    cat << 'EOF'
agentclientprotocol.com
ai.google.dev
ai.meta.com
ai.studio
aicode.clients.google.com
aicode.clients6.google.com
aicode.googleapis.com
aida.googleapis.com
aidemos.meta.com
aisandbox-pa.googleapis.com
aistudio.google.com
alkalicore-pa.clients.google.com
alkalicore-pa.clients6.google.com
alkalimakersuite-pa.clients.google.com
alkalimakersuite-pa.clients6.google.com
ant.dev
anthropic.com
anthropic.team
antigravity-pa.googleapis.com
antigravity-unleash.goog
antigravity.google
antigravity.google.com
antigravity.googleapis.com
antigravity.static.usercontent.goog
antspace.dev
anythingllm.com
appsgenaiserver-pa.clients.google.com
appsgenaiserver-pa.clients6.google.com
appsgenaiserver-pa.googleapis.com
arena.ai
artificialanalysis.ai
bard.google.com
bolt.new
browser-intake-datadoghq.com
cerebras.ai
chat.com
chatbotclaude.com
chatgpt.com
chatgpt.livekit.cloud
chatgpt.site
chutes.ai
cici.com
ciciai.com
ciciaicdn.com
clau.de
claude.ai
claude.app
claude.com
claude.dev
claude.new
claude.site
claudeacademy.com
claudemcpclient.com
claudemcpcontent.com
claudepages.dev
claudestudio.com
claudeusercontent.com
clawhub.ai
cline.bot
clipdrop.co
cloudaicompanion.googleapis.com
cloudcode-pa.googleapis.com
codeium.com
codeiumdata.com
coderabbit.ai
coderabbit.gallery.vsassets.io
cohere.ai
cohere.com
comfy.org
comfyci.org
comfyregistry.org
commandcode.ai
context7.com
copilot-proxy.githubusercontent.com
copilot-stg.com
copilot-telemetry-service.githubusercontent.com
copilot-telemetry.githubusercontent.com
copilot-workspace.githubnext.com
copilot.cloud.microsoft
copilot.com
copilot.microsoft.com
copilotprodattachments.blob.core.windows.net
coze.com
crewai.com
crixet.com
cursor-cdn.com
cursor.com
cursor.sh
cursorapi.com
cursorvm.com
daily-cloudcode-pa.googleapis.com
deepmind.com
deepmind.google
deepwiki.com
deepwiki.org
devin.ai
diabrowser.com
diabrowser.engineering
dify.ai
dola.com
dreamgen.com
duck.ai
elevenlabs.com
elevenlabs.io
elevenlabsusercontent.com
envato-static.com
envato.com
envatousercontent.com
flow.google
flow.google.com
g.ai
gateway.ai.cloudflare.com
geller-pa.googleapis.com
gemini.google
gemini.google.com
gemini.gstatic.com
geminiweb-pa.clients.google.com
geminiweb-pa.clients6.google.com
gemma.ai
generativeai.google
generativelanguage.googleapis.com
githubcopilot.com
grazie.ai
grazie.aws.intellij.net
grok.com
grok.x.com
grokbot.com
grokipedia.com
groq.com
h2o.ai
hf.co
hf.space
host.livekit.cloud
http-intake.logs.us5.datadoghq.com
huggingface.co
jasper.ai
jetbrains.ai
jules.google
jules.google.com
kimi.ai
kiro.dev
kling.ai
labs.google
labs.google.com
labstailwind.pa.googleapis.com
langchain.com
liveperson.net
llama.com
lmstudio.ai
lovable.app
lovable.dev
lovableproject.com
lovart.ai
lpsnmedia.net
magnific.com
makersuite.google.com
manus.im
manuscdn.com
marscode.com
meta.ai
metaaiusercontent.com
metaaivm.com
midjourney.com
minimax.io
mistral.ai
moonshot.ai
mozilla.ai
muse.ai
notebook.google
notebook.google.com
notebooklm-pa.googleapis.com
notebooklm.google
notebooklm.google.com
notebooklm.googleapis.com
notegpt.io
nousresearch.com
novelai.net
o1158394.ingest.us.sentry.io
o207216.ingest.sentry.io
o207216.ingest.us.sentry.io
o33249.ingest.sentry.io
o33249.ingest.us.sentry.io
oaistatic.com
oaistatsig.com
oaiusercontent.com
ollama.com
opal.google
opal.google.com
openai.com
openai.com.cdn.cloudflare.net
openai.org
openai.qualtrics.com
openaiapi-site.azureedge.net
openaiassets.blob.core.windows.net
openaicom-api-bdcpf8c6d2e9atf6.z01.azurefd.net
openaicom.imgix.net
openaicomproductionae4b.blob.core.windows.net
openaifoundation.org
openaimerge.com
openart.ai
openclaw.ai
opencode.ai
openrouter.ai
openspec.dev
oystermercury.top
perplexity.ai
perplexity.com
plannotator.ai
poe.com
poecdn.net
ppl-ai-file-upload.s3.amazonaws.com
pplx-res.cloudinary.com
pplx.ai
proactivebackend-pa.googleapis.com
production-copilot-host-westus.webpubsub.azure.com
production-openaicom-storage.azureedge.net
qoder.com
qwen.ai
qwen.com
qwenlm.ai
robinfrontend-pa.googleapis.com
searchgpt.com
servd-anthropic-website.b-cdn.net
sider.ai
sora.com
spicywriter.com
stitch.withgoogle.com
suno.ai
suno.com
syntx.ai
tabbit.ai
talkai.info
tapnow.ai
themeforest.net
trae.ai
tripo3d.ai
turn.livekit.cloud
typesafe.ai
undetectable.ai
v0.app
v0.dev
vibes.ai
webchannel-alkalimakersuite-pa.clients.google.com
webchannel-alkalimakersuite-pa.clients6.google.com
windsurf.build
windsurf.com
x.ai
youmind.ai
youmind.com
youmind.site
EOF
}

_builtin_google_core_domains() {
    cat << 'EOF'
google.com
google.com.hk
google.co.jp
google.com.tw
google.com.sg
google.co.uk
google.de
google.fr
google.ca
google.com.au
googleapis.com
gstatic.com
googleusercontent.com
googledrive.com
googlesyndication.com
googletagmanager.com
googletagservices.com
google-analytics.com
googleadservices.com
googlescholar.com
gmail.com
googlemail.com
1e100.net
goog
g.co
goo.gl
EOF
}

_builtin_youtube_core_domains() {
    cat << 'EOF'
youtube.com
googlevideo.com
ytimg.com
youtu.be
youtube-nocookie.com
youtubei.googleapis.com
youtubekids.com
youtubeeducation.com
youtubegaming.com
withyoutube.com
yt.be
yt3.ggpht.com
yt4.ggpht.com
EOF
}

# --- 共享文件锁（兼容 GNU flock 与 Alpine BusyBox flock） ---
_flock_wait() {
    local fd="$1" timeout="${2:-25}" attempts i
    attempts=$((timeout * 10))
    for ((i = 0; i <= attempts; i++)); do
        flock -n "$fd" 2>/dev/null && return 0
        ((i < attempts)) && sleep 0.1
    done
    return 1
}

_with_lock() {
    if [ "${SINGBOXLITE_LOCK_HELD:-0}" = "1" ] || ! command -v flock >/dev/null 2>&1; then
        "$@"
        return $?
    fi
    (
        mkdir -p "$SINGBOX_DIR" 2>/dev/null || exit 1
        chmod 700 "$SINGBOX_DIR" 2>/dev/null || true
        exec 9>"$LOCK_FILE" || exit 1
        if ! _flock_wait 9 25; then
            _error "等待配置锁超时 (${LOCK_FILE})，请确认无其他管理脚本正在写入。"
            exit 1
        fi
        export SINGBOXLITE_LOCK_HELD=1
        "$@"
    )
}

# --- 系统环境、依赖与内存计算 ---
INIT_SYSTEM=""
SERVICE_FILE=""

_detect_init_system() {
    if [ -n "${SBN_FORCE_INIT:-}" ]; then
        INIT_SYSTEM="$SBN_FORCE_INIT"
        return 0
    fi
    if [ -f /sbin/openrc-run ] || command -v rc-service >/dev/null 2>&1; then
        INIT_SYSTEM="openrc"
        SERVICE_FILE="/etc/init.d/sing-box"
    elif command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
        INIT_SYSTEM="systemd"
        SERVICE_FILE="/etc/systemd/system/sing-box.service"
    else
        INIT_SYSTEM="direct"
        SERVICE_FILE=""
    fi
}

_get_os_pretty_name() {
    local name=""
    if [ -f /etc/os-release ]; then
        name=$(awk -F= '/^PRETTY_NAME=/{gsub(/"/,"",$2); print $2; exit}' /etc/os-release 2>/dev/null)
        [ -z "$name" ] && name=$(awk -F= '/^NAME=/{gsub(/"/,"",$2); print $2; exit}' /etc/os-release 2>/dev/null)
    fi
    [ -z "$name" ] && name="$(uname -s) $(uname -m)"
    printf '%s' "$name"
}

_calc_gomemlimit_mib() {
    local mem_kb=0 mem_mb=0 cg_bytes=""
    if [ -r /proc/meminfo ]; then
        mem_kb=$(awk '/^MemTotal:/ {print $2; exit}' /proc/meminfo 2>/dev/null)
    fi
    mem_mb=$(( ${mem_kb:-524288} / 1024 ))
    for cg_path in /sys/fs/cgroup/memory.max /sys/fs/cgroup/memory/memory.limit_in_bytes; do
        if [ -r "$cg_path" ]; then
            cg_bytes=$(cat "$cg_path" 2>/dev/null)
            if [[ "$cg_bytes" =~ ^[0-9]+$ ]] && [ "$cg_bytes" -gt 0 ] && [ "$cg_bytes" -lt 68719476736 ]; then
                local cg_mb=$(( cg_bytes / 1048576 ))
                [ "$cg_mb" -gt 0 ] && [ "$cg_mb" -lt "$mem_mb" ] && mem_mb="$cg_mb"
            fi
        fi
    done
    if [ "$mem_mb" -le 160 ]; then
        echo 40
    elif [ "$mem_mb" -le 300 ]; then
        echo 72
    elif [ "$mem_mb" -le 600 ]; then
        echo 140
    else
        echo 256
    fi
}

_ensure_dependencies() {
    local missing=()
    command -v curl >/dev/null 2>&1 || missing+=("curl")
    command -v jq >/dev/null 2>&1 || missing+=("jq")
    command -v tar >/dev/null 2>&1 || missing+=("tar")
    command -v base64 >/dev/null 2>&1 || missing+=("coreutils")
    [ "${#missing[@]}" -eq 0 ] && return 0

    _info "检测到缺少基础工具 (${missing[*]})，正在自动安装..."
    if command -v apk >/dev/null 2>&1; then
        apk add --no-cache curl jq tar gzip ca-certificates util-linux >/dev/null 2>&1
    elif command -v apt-get >/dev/null 2>&1; then
        apt-get update -qq >/dev/null 2>&1 || true
        DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
            curl jq tar gzip ca-certificates util-linux >/dev/null 2>&1
    elif command -v dnf >/dev/null 2>&1; then
        dnf install -y curl jq tar gzip ca-certificates util-linux >/dev/null 2>&1
    elif command -v yum >/dev/null 2>&1; then
        yum install -y curl jq tar gzip ca-certificates util-linux >/dev/null 2>&1
    fi

    for cmd in curl jq tar base64; do
        if ! command -v "$cmd" >/dev/null 2>&1; then
            _error "必要依赖 [$cmd] 安装失败，请手动安装后重试。"
            return 1
        fi
    done
    _success "基础依赖就绪。"
}

# --- 网络探测、端口冲突与 SSH 防失联校验 ---
CACHED_IPV4=""
CACHED_IPV6=""

_detect_public_ips() {
    local force="${1:-0}"
    if [ "$force" = "1" ] || { [ -z "$CACHED_IPV4" ] && [ -z "$CACHED_IPV6" ]; }; then
        CACHED_IPV4=$(curl -fsS4 --max-time 3 https://icanhazip.com 2>/dev/null | tr -d '[:space:]' \
            || curl -fsS4 --max-time 3 https://api.ipify.org 2>/dev/null | tr -d '[:space:]' || true)
        CACHED_IPV6=$(curl -fsS6 --max-time 3 https://icanhazip.com 2>/dev/null | tr -d '[:space:]' \
            || curl -fsS6 --max-time 3 https://api6.ipify.org 2>/dev/null | tr -d '[:space:]' || true)
    fi
}

_mask_addr() {
    local addr="$1"
    [ -n "$addr" ] || { printf '未知'; return; }
    if [[ "$addr" =~ ^([0-9]+)\.([0-9]+)\.([0-9]+)\.([0-9]+)$ ]]; then
        printf '%s.%s.*.%s' "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}" "${BASH_REMATCH[4]}"
    elif [[ "$addr" == *:* ]]; then
        local first="${addr%%:*}" last="${addr##*:}"
        printf '%s:****:%s' "$first" "$last"
    else
        local len=${#addr}
        if (( len <= 8 )); then
            printf '***%s' "${addr: -3}"
        else
            printf '%s***%s' "${addr:0:3}" "${addr: -5}"
        fi
    fi
}

_detect_ssh_ports() {
    local ports=" " p
    if [ -n "${SSH_CONNECTION:-}" ]; then
        p=$(awk '{print $4}' <<< "$SSH_CONNECTION")
        [[ "$p" =~ ^[0-9]+$ ]] && ports+="${p} "
    fi
    if [ -f /etc/ssh/sshd_config ]; then
        while IFS= read -r p; do
            [[ "$p" =~ ^[0-9]+$ ]] && [[ "$ports" != *" ${p} "* ]] && ports+="${p} "
        done < <(awk '/^[[:space:]]*Port[[:space:]]+[0-9]+/ {print $2}' /etc/ssh/sshd_config 2>/dev/null)
    fi
    for p in /etc/ssh/sshd_config.d/*.conf; do
        [ -f "$p" ] || continue
        while IFS= read -r subp; do
            [[ "$subp" =~ ^[0-9]+$ ]] && [[ "$ports" != *" ${subp} "* ]] && ports+="${subp} "
        done < <(awk '/^[[:space:]]*Port[[:space:]]+[0-9]+/ {print $2}' "$p" 2>/dev/null)
    done
    [[ "$ports" == " " ]] && ports=" 22 "
    printf '%s' "$ports"
}

_is_ssh_port() {
    local port="$1" ssh_ports
    ssh_ports=$(_detect_ssh_ports)
    [[ "$ssh_ports" == *" ${port} "* ]]
}

_is_port_in_use() {
    local port="$1" proto="${2:-tcp}" exclude_tag="${3:-}"
    # 1. 防失联红线：禁止占用当前 SSH 端口
    if _is_ssh_port "$port"; then
        _error "安全拦截：端口 ${port} 是当前 SSH 远程管理端口，禁止占用以防服务器失联！"
        return 0
    fi
    # 2. 检查已有 sing-box 配置中的端口
    if [ -s "$CONFIG_FILE" ]; then
        if jq -e --argjson p "$port" --arg ex "$exclude_tag" \
            '.inbounds[]? | select((.tag // "") != $ex and (.listen_port // 0) == $p)' "$CONFIG_FILE" >/dev/null 2>&1; then
            _warn "端口 ${port} 已被当前 sing-box 节点占用。"
            return 0
        fi
    fi
    if [ -s "$RELAY_CONFIG_FILE" ]; then
        if jq -e --argjson p "$port" '.inbounds[]? | select((.listen_port // 0) == $p)' "$RELAY_CONFIG_FILE" >/dev/null 2>&1; then
            _warn "端口 ${port} 已被 relay.json 中转配置占用。"
            return 0
        fi
    fi
    # 3. 检查操作系统套接字监听
    if command -v ss >/dev/null 2>&1; then
        if [[ "$proto" == *"tcp"* ]] && ss -lnpt 2>/dev/null | awk '{print $4}' | grep -Eq "(^|:|\\])${port}$"; then
            _warn "系统 TCP 端口 ${port} 已有进程正在监听。"
            return 0
        fi
        if [[ "$proto" == *"udp"* ]] && ss -lnpu 2>/dev/null | awk '{print $5}' | grep -Eq "(^|:|\\])${port}$"; then
            _warn "系统 UDP 端口 ${port} 已有进程正在监听。"
            return 0
        fi
    elif command -v netstat >/dev/null 2>&1; then
        if [[ "$proto" == *"tcp"* ]] && netstat -lnpt 2>/dev/null | awk '{print $4}' | grep -Eq "(^|:)${port}$"; then
            _warn "系统 TCP 端口 ${port} 已有进程正在监听。"
            return 0
        fi
        if [[ "$proto" == *"udp"* ]] && netstat -lnpu 2>/dev/null | awk '{print $4}' | grep -Eq "(^|:)${port}$"; then
            _warn "系统 UDP 端口 ${port} 已有进程正在监听。"
            return 0
        fi
    fi
    return 1
}

_find_ephemeral_local_port() {
    local i p
    for ((i = 0; i < 20; i++)); do
        p=$(( 38000 + (RANDOM % 20000) ))
        if command -v ss >/dev/null 2>&1; then
            ss -lnpt 2>/dev/null | awk '{print $4}' | grep -Eq ":${p}$" || { echo "$p"; return 0; }
        else
            echo "$p"; return 0
        fi
    done
    echo 49188
}

# --- URL / Base64 / IP / Hostname 工具函数 ---
_url_encode() {
    printf '%s' "$1" | jq -sRr @uri
}

_url_decode() {
    local encoded="${1//+/ }"
    printf '%b' "${encoded//%/\\x}"
}

_b64_decode_safe() {
    local raw="$1" norm pad_mod
    raw=$(printf '%s' "$raw" | tr -d '\r\n ')
    [ -n "$raw" ] || return 1
    norm="${raw//-/+}"
    norm="${norm//_/\/}"
    norm="${norm%%=*}"
    pad_mod=$(( ${#norm} % 4 ))
    case "$pad_mod" in
        0) ;;
        2) norm="${norm}==" ;;
        3) norm="${norm}=" ;;
        *) return 1 ;;
    esac
    printf '%s' "$norm" | base64 -d 2>/dev/null
}

_b64_encode_nopad() {
    printf '%s' "$1" | base64 | tr -d '\r\n='
}

_is_ipv4() {
    local ip="$1" o
    [[ "$ip" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] || return 1
    local IFS='.'
    for o in $ip; do
        (( 10#$o >= 0 && 10#$o <= 255 )) || return 1
    done
    return 0
}

_is_ipv6() {
    local ip="$1"
    [[ "$ip" == *:* && "$ip" =~ ^[0-9A-Fa-f:.]+$ ]]
}

_is_valid_host() {
    local h="$1"
    [ -n "$h" ] || return 1
    [[ "$h" != *[[:space:]/\?\#\@\"\'\\]* ]] || return 1
    if _is_ipv4 "$h" || _is_ipv6 "$h"; then
        return 0
    fi
    [[ "$h" =~ ^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$ ]]
}

_is_valid_port() {
    [[ "$1" =~ ^[0-9]+$ ]] && (( 10#$1 >= 1 && 10#$1 <= 65535 ))
}

_split_host_port() {
    local ep="$1"
    PARSED_HOST=""
    PARSED_PORT=""
    if [[ "$ep" =~ ^\[([^]]+)\]:([0-9]+)$ ]]; then
        PARSED_HOST="${BASH_REMATCH[1]}"
        PARSED_PORT="${BASH_REMATCH[2]}"
    elif [[ "$ep" =~ ^([^:]+):([0-9]+)$ ]]; then
        PARSED_HOST="${BASH_REMATCH[1]}"
        PARSED_PORT="${BASH_REMATCH[2]}"
    else
        return 1
    fi
    _is_valid_host "$PARSED_HOST" && _is_valid_port "$PARSED_PORT"
}

declare -A URI_Q=()
_parse_uri_query() {
    local q="$1" pair k v
    URI_Q=()
    [ -n "$q" ] || return 0
    local IFS='&'
    local -a pairs
    read -r -a pairs <<< "$q"
    for pair in "${pairs[@]}"; do
        [ -n "$pair" ] || continue
        if [[ "$pair" == *=* ]]; then
            k=$(_url_decode "${pair%%=*}")
            v=$(_url_decode "${pair#*=}")
        else
            k=$(_url_decode "$pair")
            v=""
        fi
        URI_Q["$k"]="$v"
    done
}

# --- 状态文件初始化、原子写入、存量接管与备份回滚 ---
_atomic_write_json() {
    local target="$1" content_file="$2"
    jq empty "$content_file" >/dev/null 2>&1 || { _error "JSON 格式校验未通过，拒绝写入 ${target}"; return 1; }
    if [ "$DRY_RUN" = "1" ]; then
        _info "[DRY-RUN] 拟原子更新文件: ${target}"
        return 0
    fi
    mkdir -p "$(dirname "$target")" || return 1
    local tmp
    tmp=$(mktemp "${target}.tmp.XXXXXX") || return 1
    cat "$content_file" > "$tmp" || { rm -f "$tmp"; return 1; }
    chmod 600 "$tmp" 2>/dev/null || true
    mv -f "$tmp" "$target" || { rm -f "$tmp"; return 1; }
    return 0
}

_init_state_and_config() {
    mkdir -p "$SINGBOX_DIR" "$BACKUP_DIR" 2>/dev/null || true
    chmod 700 "$SINGBOX_DIR" "$BACKUP_DIR" 2>/dev/null || true

    # 若检测到存量 config.json（如 singbox-lite 创建的入站节点）且首次运行 sbn，先留存一份初始完整快照
    if [ -s "$CONFIG_FILE" ] && [ ! -f "$STATE_FILE" ]; then
        local init_bak="${BACKUP_DIR}/initial-before-sbn-$(date +%Y%m%d_%H%M%S)"
        mkdir -p "$init_bak" 2>/dev/null || true
        cp -pf "$CONFIG_FILE" "$init_bak/config.json" 2>/dev/null || true
        [ -f "$RELAY_CONFIG_FILE" ] && cp -pf "$RELAY_CONFIG_FILE" "$init_bak/relay.json" 2>/dev/null || true
        [ -f "$LEGACY_METADATA_FILE" ] && cp -pf "$LEGACY_METADATA_FILE" "$init_bak/metadata.json" 2>/dev/null || true
        [ -f "$LEGACY_CLASH_FILE" ] && cp -pf "$LEGACY_CLASH_FILE" "$init_bak/clash.yaml" 2>/dev/null || true
    fi

    if [ ! -s "$CONFIG_FILE" ]; then
        local tmp_cfg
        tmp_cfg=$(mktemp)
        cat > "$tmp_cfg" << 'EOF'
{
  "log": {
    "level": "warn",
    "timestamp": true
  },
  "dns": {
    "servers": [
      {
        "type": "local",
        "tag": "dns-local",
        "prefer_go": true
      }
    ],
    "final": "dns-local",
    "strategy": "prefer_ipv4"
  },
  "inbounds": [],
  "outbounds": [
    {
      "type": "direct",
      "tag": "direct"
    }
  ],
  "route": {
    "default_domain_resolver": {
      "server": "dns-local",
      "strategy": "prefer_ipv4"
    },
    "rules": [
      {
        "action": "sniff",
        "timeout": "300ms"
      }
    ],
    "final": "direct"
  },
  "experimental": {
    "cache_file": {
      "enabled": true,
      "path": "/usr/local/etc/sing-box/cache.db"
    }
  }
}
EOF
        _atomic_write_json "$CONFIG_FILE" "$tmp_cfg"
        rm -f "$tmp_cfg"
    fi

    if [ ! -s "$STATE_FILE" ]; then
        local cur_strategy="prefer_ipv4"
        cur_strategy=$(jq -r '.dns.strategy // "prefer_ipv4"' "$CONFIG_FILE" 2>/dev/null || echo "prefer_ipv4")
        local tmp_st
        tmp_st=$(mktemp)
        jq -n --arg strat "$cur_strategy" --arg mirror "$SRS_MIRROR_JSDELIVR" --arg peer_pub "$WARP_DEFAULT_PEER_PUBKEY" '{
            version: 1,
            settings: {
                dns_server: "local",
                dns_strategy: $strat,
                srs_base_url: $mirror,
                sniff: true
            },
            inbounds_meta: {},
            outbounds: [],
            warp: {
                enabled: false,
                tag: "warp-out",
                endpoint_host: "engage.cloudflareclient.com",
                endpoint_port: 2408,
                mtu: 1280,
                private_key: "",
                public_key: "",
                peer_public_key: $peer_pub,
                v4: "172.16.0.2",
                v6: "",
                reserved: [0, 0, 0],
                endpoint_strategy: "prefer_ipv4"
            },
            routing: {
                final: "direct",
                rules: []
            }
        }' > "$tmp_st"
        _atomic_write_json "$STATE_FILE" "$tmp_st"
        rm -f "$tmp_st"
    fi

    _sync_existing_inbounds_meta
}

# 自动同步 config.json 中已有入站节点（无缝兼容 0xdabiaoge/singbox-lite 存量节点）
_sync_existing_inbounds_meta() {
    [ -s "$CONFIG_FILE" ] && [ -s "$STATE_FILE" ] || return 0
    local legacy_meta="{}"
    if [ -s "$LEGACY_METADATA_FILE" ] && jq empty "$LEGACY_METADATA_FILE" >/dev/null 2>&1; then
        legacy_meta=$(cat "$LEGACY_METADATA_FILE")
    fi

    # 尝试从 singbox-lite 的 clash.yaml 提取端口对应的客户端连接地址 (例如已绑定的 IPv6 地址)
    local port_host_map="{}"
    if [ -s "$LEGACY_CLASH_FILE" ]; then
        local pairs
        pairs=$(awk '
            /port:[[:space:]]*[0-9]+/ {
                p=$0; sub(/.*port:[[:space:]]*/, "", p); sub(/[^0-9].*/, "", p)
            }
            /server:[[:space:]]*/ {
                s=$0; sub(/.*server:[[:space:]]*/, "", s); gsub(/["\047[:space:],}]/, "", s)
            }
            /name:[[:space:]]*/ {
                n=$0; sub(/.*name:[[:space:]]*/, "", n); gsub(/^["\047]|["\047,}]$/, "", n)
            }
            p != "" && s != "" {
                printf "%s\t%s\t%s\n", p, s, n
                p=""; s=""; n=""
            }
        ' "$LEGACY_CLASH_FILE" 2>/dev/null || true)
        if [ -n "$pairs" ]; then
            port_host_map=$(printf '%s\n' "$pairs" | jq -Rn '
                [inputs | split("\t") | select(length >= 2 and .[0] != "" and .[1] != "") | {key: .[0], value: {host: .[1], name: (.[2] // "")}}]
                | from_entries
            ' 2>/dev/null || echo "{}")
        fi
    fi

    local tmp_st
    tmp_st=$(mktemp)
    if jq --slurpfile cfg "$CONFIG_FILE" \
          --argjson lmeta "$legacy_meta" \
          --argjson phmap "$port_host_map" '
        ($cfg[0].inbounds // []) as $inbs
        | .inbounds_meta = (
            (.inbounds_meta // {}) as $cur
            | reduce $inbs[] as $inb ($cur;
                ($inb.tag // "") as $tag
                | if $tag == "" then .
                  else
                    (($inb.listen_port // 0) | tostring) as $pstr
                    | ($cur[$tag] // {}) as $old
                    | ($lmeta[$tag] // {}) as $lm
                    | ($phmap[$pstr] // {}) as $ph
                    | .[$tag] = {
                        name: ($old.name // (if ($ph.name // "") != "" then $ph.name else $tag end)),
                        host: ($old.host // ($ph.host // "")),
                        ext_port: ($old.ext_port // ($inb.listen_port // 0)),
                        public_key: ($old.public_key // ($lm.publicKey // "")),
                        short_id: ($old.short_id // ($lm.shortId // ($inb.tls.reality.short_id[0] // ""))),
                        cert_path: ($old.cert_path // ($inb.tls.certificate_path // "")),
                        key_path: ($old.key_path // ($inb.tls.key_path // "")),
                        insecure: (if ($old | has("insecure")) then $old.insecure else (($inb.tls.certificate_path // "") != "") end)
                    }
                  end
            )
        )
    ' "$STATE_FILE" > "$tmp_st" 2>/dev/null; then
        _atomic_write_json "$STATE_FILE" "$tmp_st" >/dev/null 2>&1 || true
    fi
    rm -f "$tmp_st"
}

_service_uses_relay_json() {
    [ -z "$INIT_SYSTEM" ] && _detect_init_system
    if [ -n "$SERVICE_FILE" ] && [ -f "$SERVICE_FILE" ] && grep -Fq "relay.json" "$SERVICE_FILE" 2>/dev/null; then
        return 0
    fi
    return 1
}

_preflight_check_config() {
    local candidate_cfg="$1"
    if [ ! -x "$SINGBOX_BIN" ]; then
        # 核心尚未安装时仅做严格 JSON 语法校验
        jq empty "$candidate_cfg" >/dev/null 2>&1
        return $?
    fi
    if _service_uses_relay_json; then
        if [ ! -s "$RELAY_CONFIG_FILE" ]; then
            printf '%s\n' '{"inbounds":[],"outbounds":[],"route":{"rules":[]}}' > "$RELAY_CONFIG_FILE"
            chmod 600 "$RELAY_CONFIG_FILE" 2>/dev/null || true
        fi
        "$SINGBOX_BIN" check -c "$candidate_cfg" -c "$RELAY_CONFIG_FILE"
    else
        "$SINGBOX_BIN" check -c "$candidate_cfg"
    fi
}

_create_backup_snapshot() {
    local reason="${1:-change}" ts snap_dir
    [ "$DRY_RUN" = "1" ] && return 0
    ts=$(date +%Y%m%d_%H%M%S)
    snap_dir="${BACKUP_DIR}/${ts}_${reason}"
    mkdir -p "$snap_dir" || return 1
    chmod 700 "$snap_dir" 2>/dev/null || true
    [ -f "$CONFIG_FILE" ] && cp -pf "$CONFIG_FILE" "$snap_dir/config.json"
    [ -f "$STATE_FILE" ] && cp -pf "$STATE_FILE" "$snap_dir/sbn_state.json"
    # 清理超出保留上限的历史快照（保留 initial-before-sbn-* 初始备份不动）
    local snaps=() d
    while IFS= read -r d; do
        [ -n "$d" ] && snaps+=("$d")
    done < <(ls -1dt "${BACKUP_DIR}"/20* 2>/dev/null || true)
    if (( ${#snaps[@]} > MAX_BACKUPS )); then
        local idx
        for ((idx = MAX_BACKUPS; idx < ${#snaps[@]}; idx++)); do
            rm -rf -- "${snaps[$idx]}" 2>/dev/null || true
        done
    fi
    printf '%s' "$snap_dir"
}

# --- 核心编译器：将 sbn_state.json + 存量 inbounds 编译为 sing-box 1.12~1.14+ 标准配置 ---
_build_dns_block_json() {
    local addr="$1" strategy="$2" type="udp" server="" port=53 path="" need_boot=0
    case "$strategy" in
        prefer_ipv4|prefer_ipv6|ipv4_only|ipv6_only) ;;
        *) strategy="prefer_ipv4" ;;
    esac

    if [ "$addr" = "local" ] || [ -z "$addr" ]; then
        jq -cn --arg st "$strategy" '{
            servers: [{type:"local", tag:"dns-local", prefer_go:true}],
            final: "dns-local",
            strategy: $st
        }'
        return 0
    elif [[ "$addr" =~ ^https://(\[[^]]+\]|[^/:]+)(:([0-9]+))?(/.*)?$ ]]; then
        type="https"; server="${BASH_REMATCH[1]}"; port="${BASH_REMATCH[3]:-443}"; path="${BASH_REMATCH[4]:-/dns-query}"
    elif [[ "$addr" =~ ^tls://(\[[^]]+\]|[^/:]+)(:([0-9]+))?/?$ ]]; then
        type="tls"; server="${BASH_REMATCH[1]}"; port="${BASH_REMATCH[3]:-853}"
    elif [[ "$addr" =~ ^tcp://(\[[^]]+\]|[^/:]+)(:([0-9]+))?/?$ ]]; then
        type="tcp"; server="${BASH_REMATCH[1]}"; port="${BASH_REMATCH[3]:-53}"
    elif [[ "$addr" =~ ^udp://(\[[^]]+\]|[^/:]+)(:([0-9]+))?/?$ ]]; then
        type="udp"; server="${BASH_REMATCH[1]}"; port="${BASH_REMATCH[3]:-53}"
    else
        type="udp"; server="$addr"; port=53
    fi

    server="${server#[}"; server="${server%]}"
    if ! _is_ipv4 "$server" && ! _is_ipv6 "$server"; then
        need_boot=1
    fi

    jq -cn --arg tp "$type" --arg sv "$server" --argjson pt "$port" --arg pa "$path" \
           --arg st "$strategy" --argjson nb "$need_boot" '
        ({type:$tp, tag:"dns-local", server:$sv, server_port:$pt}
         + (if $tp == "https" then {path:$pa} else {} end)
         + (if $nb == 1 then {domain_resolver:"dns-bootstrap"} else {} end)
        ) as $main_srv
        | {
            servers: (if $nb == 1 then [{type:"local", tag:"dns-bootstrap", prefer_go:true}, $main_srv] else [$main_srv] end),
            final: "dns-local",
            strategy: $st
          }
    '
}

_compile_config_to_file() {
    local state_path="$1" base_cfg_path="$2" out_cfg_path="$3"
    local dns_addr dns_strat dns_json g_core_json yt_core_json
    dns_addr=$(jq -r '.settings.dns_server // "local"' "$state_path")
    dns_strat=$(jq -r '.settings.dns_strategy // "prefer_ipv4"' "$state_path")
    dns_json=$(_build_dns_block_json "$dns_addr" "$dns_strat") || return 1
    g_core_json=$(_builtin_google_core_domains | jq -R 'select(length > 0)' | jq -sc '.')
    yt_core_json=$(_builtin_youtube_core_domains | jq -R 'select(length > 0)' | jq -sc '.')

    jq --slurpfile st "$state_path" \
       --argjson dns_blk "$dns_json" \
       --argjson g_core "$g_core_json" \
       --argjson yt_core "$yt_core_json" \
       --arg cache_path "$CACHE_DB_FILE" '
        ($st[0]) as $s
        | ($s.settings.dns_strategy // "prefer_ipv4") as $dstrat
        | ($s.settings.srs_base_url // "https://testingcf.jsdelivr.net/gh/SagerNet/sing-geosite@rule-set") as $srs_base
        | ($s.warp // {}) as $w
        | (($w.enabled == true) and (($w.private_key // "") != "")) as $warp_ready

        # 1. 构建有效出站标签集合（防止已删除出口遗留在规则中导致启动失败）
        | (["direct"]
           + (if $warp_ready then [$w.tag // "warp-out"] else [] end)
           + [($s.outbounds // [])[] | .tag]
          ) as $valid_out_tags

        # 2. 组装 endpoints (WARP WireGuard 纯用户态模式 system:false，适配 LXC/NAT 容器)
        | (if $warp_ready then
            [{
                type: "wireguard",
                tag: ($w.tag // "warp-out"),
                system: false,
                mtu: ($w.mtu // 1280),
                address: (
                    [(if ($w.v4 // "") != "" then (if ($w.v4 | contains("/")) then $w.v4 else ($w.v4 + "/32") end) else empty end),
                     (if ($w.v6 // "") != "" then (if ($w.v6 | contains("/")) then $w.v6 else ($w.v6 + "/128") end) else empty end)]
                ),
                private_key: $w.private_key,
                peers: [{
                    address: ($w.endpoint_host // "engage.cloudflareclient.com"),
                    port: (($w.endpoint_port // 2408) | tonumber),
                    public_key: ($w.peer_public_key // "bmXOC+F1FxEMF9dyiK2H5/1SUtzH0JuVo51h2wPfgyo="),
                    allowed_ips: ["0.0.0.0/0", "::/0"],
                    persistent_keepalive_interval: 25,
                    reserved: ($w.reserved // [0, 0, 0])
                }],
                domain_resolver: {
                    server: "dns-local",
                    strategy: ($w.endpoint_strategy // $dstrat)
                }
            }]
          else [] end) as $endpoints

        # 3. 组装 outbounds (direct + 所有导入的第三方落地出口，自动为域名服务器补齐 domain_resolver)
        | ([{type: "direct", tag: "direct"}]
           + [($s.outbounds // [])[] | .config
              | if ((.server // "") != "" and ((.server | test("^[0-9.]+$")) | not) and ((.server | contains(":")) | not) and ((has("domain_resolver")) | not))
                then . + {domain_resolver: {server: "dns-local", strategy: $dstrat}}
                else . end
             ]
          ) as $outbounds

        # 4. 归一化启用中的分流规则（展开内置预设并校验目标出口有效性）
        | [($s.routing.rules // [])[]
           | select((.enabled // true) == true)
           | (if (.preset // "") == "google-no-youtube" then
                .rule_sets = (((.rule_sets // []) + ["geosite-google"]) | unique)
                | .domains = (((.domains // []) + $g_core) | unique)
                | .exclude_rule_sets = (((.exclude_rule_sets // []) + ["geosite-youtube"]) | unique)
                | .exclude_domains = (((.exclude_domains // []) + $yt_core) | unique)
              elif (.preset // "") == "youtube" then
                .rule_sets = (((.rule_sets // []) + ["geosite-youtube"]) | unique)
                | .domains = (((.domains // []) + $yt_core) | unique)
              elif (.preset // "") == "google-all" then
                .rule_sets = (((.rule_sets // []) + ["geosite-google"]) | unique)
                | .domains = (((.domains // []) + $g_core) | unique)
              else . end)
           | (.outbound // "") as $ro
           | select(
               ($ro == "reject" or $ro == "block")
               or (($valid_out_tags | index($ro)) != null)
             )
          ] as $active_rules

        # 5. 收集所有被引用的远程 SRS 规则集
        | ([ $active_rules[] | ((.rule_sets // [])[], (.exclude_rule_sets // [])[]) ] | unique) as $used_srs
        | [ $used_srs[] | {
              type: "remote",
              tag: .,
              format: "binary",
              url: ($srs_base + "/" + . + ".srs"),
              download_detour: "direct",
              update_interval: "1d"
          } ] as $rule_sets_cfg

        # 6. 编译每条有序分流规则（多条件使用显式 logical OR，排除条件使用显式 logical AND + invert:true）
        | ([if ($s.settings.sniff // true) then {action: "sniff", timeout: "300ms"} else empty end]
           + [ $active_rules[] |
               (
                 [ (if ((.rule_sets // []) | length) > 0 then {rule_set: .rule_sets} else empty end),
                   (if ((.full_domains // []) | length) > 0 then {domain: .full_domains} else empty end),
                   (if ((.domains // []) | length) > 0 then {domain_suffix: .domains} else empty end),
                   (if ((.domain_keywords // []) | length) > 0 then {domain_keyword: .domain_keywords} else empty end),
                   (if ((.ip_cidrs // []) | length) > 0 then {ip_cidr: .ip_cidrs} else empty end)
                 ]
               ) as $pos_list
               | select(($pos_list | length) > 0)
               | (if ($pos_list | length) == 1 then $pos_list[0]
                  else {type: "logical", mode: "or", rules: $pos_list} end) as $pos_obj
               | (
                   [ (if ((.exclude_rule_sets // []) | length) > 0 then {rule_set: .exclude_rule_sets} else empty end),
                     (if ((.exclude_domains // []) | length) > 0 then {domain_suffix: .exclude_domains} else empty end)
                   ]
                 ) as $neg_list
               | (if (.outbound == "reject" or .outbound == "block")
                  then {action: "reject"}
                  else {action: "route", outbound: .outbound} end) as $act_obj
               | if ($neg_list | length) == 0 then
                   ($pos_obj + $act_obj)
                 else
                   (if ($neg_list | length) == 1 then ($neg_list[0] + {invert: true})
                    else {type: "logical", mode: "or", invert: true, rules: $neg_list} end) as $neg_obj
                   | ({type: "logical", mode: "and", rules: [$pos_obj, $neg_obj]} + $act_obj)
                 end
             ]
          ) as $compiled_rules

        # 7. 校验默认兜底 final 出口
        | (($s.routing.final // "direct")) as $req_final
        | (if (($valid_out_tags | index($req_final)) != null)
           then $req_final
           else "direct" end) as $final_out

        # 8. 在完整保留存量 .inbounds / .ntp / .log 的前提下合成新配置
        | .log = (.log // {level: "warn", timestamp: true})
        | .dns = $dns_blk
        | .inbounds = (.inbounds // [])
        | (if ($endpoints | length) > 0 then .endpoints = $endpoints else del(.endpoints) end)
        | .outbounds = $outbounds
        | .route = {
            default_domain_resolver: {
                server: "dns-local",
                strategy: $dstrat
            },
            rule_set: $rule_sets_cfg,
            rules: $compiled_rules,
            final: $final_out
          }
        | (if (($rule_sets_cfg | length) == 0) then del(.route.rule_set) else . end)
        | .experimental = ((.experimental // {}) * {
            cache_file: {
                enabled: true,
                path: $cache_path
            }
          })
    ' "$base_cfg_path" > "$out_cfg_path"
}

# 事务提交：快照备份 -> 编译新配置 -> sing-box check 预检 -> 原子替换 -> 平滑重启服务 -> 失败自动回滚
_apply_state_transaction() {
    local candidate_state="$1" reason="${2:-update}" restart_if_running="${3:-1}"
    local candidate_cfg snap_dir check_err=""

    candidate_cfg=$(mktemp "${CONFIG_FILE}.candidate.XXXXXX") || return 1
    if ! _compile_config_to_file "$candidate_state" "$CONFIG_FILE" "$candidate_cfg"; then
        _error "编译 sing-box 配置文件失败，未修改任何现有文件。"
        rm -f "$candidate_cfg"
        return 1
    fi

    if ! check_err=$(_preflight_check_config "$candidate_cfg" 2>&1); then
        _error "sing-box 配置预检未通过，已拒绝变更！"
        echo -e "  ${DIM}${check_err}${NC}" >&2
        rm -f "$candidate_cfg"
        return 1
    fi

    if [ "$DRY_RUN" = "1" ]; then
        _success "[DRY-RUN] 配置编译与 sing-box check 校验全部通过（未写入磁盘、未重启服务）。"
        rm -f "$candidate_cfg"
        return 0
    fi

    snap_dir=$(_create_backup_snapshot "$reason") || {
        _error "创建变更前备份快照失败，已中止写入。"
        rm -f "$candidate_cfg"
        return 1
    }

    if ! _atomic_write_json "$STATE_FILE" "$candidate_state" || ! _atomic_write_json "$CONFIG_FILE" "$candidate_cfg"; then
        _error "写入配置失败，正在从快照回滚..."
        [ -f "$snap_dir/sbn_state.json" ] && cp -pf "$snap_dir/sbn_state.json" "$STATE_FILE"
        [ -f "$snap_dir/config.json" ] && cp -pf "$snap_dir/config.json" "$CONFIG_FILE"
        rm -f "$candidate_cfg"
        return 1
    fi
    rm -f "$candidate_cfg"

    if [ "$restart_if_running" = "1" ] && [ -x "$SINGBOX_BIN" ]; then
        if _is_service_running || [ "$(jq '.inbounds | length' "$CONFIG_FILE" 2>/dev/null || echo 0)" -gt 0 ]; then
            if ! _service_action restart >/dev/null 2>&1; then
                _error "服务重启后未正常存活，正在自动回滚至上一可用快照 (${snap_dir##*/})..."
                [ -f "$snap_dir/sbn_state.json" ] && cp -pf "$snap_dir/sbn_state.json" "$STATE_FILE"
                [ -f "$snap_dir/config.json" ] && cp -pf "$snap_dir/config.json" "$CONFIG_FILE"
                _service_action restart >/dev/null 2>&1 || true
                return 1
            fi
        fi
    fi

    return 0
}

# --- 服务生命周期管理（兼容 systemd / OpenRC / direct 容器后台） ---
_is_pid_singbox() {
    local pid="$1"
    [[ "$pid" =~ ^[0-9]+$ ]] && [ "$pid" -gt 1 ] || return 1
    kill -0 "$pid" 2>/dev/null || return 1
    if [ -r "/proc/${pid}/cmdline" ]; then
        tr '\0' ' ' < "/proc/${pid}/cmdline" 2>/dev/null | grep -Fq "sing-box"
    else
        ps -p "$pid" -o args= 2>/dev/null | grep -Fq "sing-box"
    fi
}

_is_service_running() {
    [ -z "$INIT_SYSTEM" ] && _detect_init_system
    case "$INIT_SYSTEM" in
        systemd) systemctl is-active --quiet sing-box 2>/dev/null ;;
        openrc)  rc-service sing-box status 2>/dev/null | grep -qi "started" ;;
        direct)
            [ -s "$PID_FILE" ] && _is_pid_singbox "$(cat "$PID_FILE" 2>/dev/null)"
            ;;
        *) return 1 ;;
    esac
}

_ensure_service_file() {
    [ -z "$INIT_SYSTEM" ] && _detect_init_system
    [ "$DRY_RUN" = "1" ] && return 0
    local mem_mib
    mem_mib=$(_calc_gomemlimit_mib)

    case "$INIT_SYSTEM" in
        systemd)
            [ -f "$SERVICE_FILE" ] && return 0
            cat > "$SERVICE_FILE" << EOF
[Unit]
Description=sing-box service
Documentation=https://sing-box.sagernet.org
After=network.target nss-lookup.target

[Service]
Environment="GOMEMLIMIT=${mem_mib}MiB"
ExecStart=${SINGBOX_BIN} run -c ${CONFIG_FILE}
Restart=on-failure
RestartSec=3s
LimitNOFILE=infinity

[Install]
WantedBy=multi-user.target
EOF
            systemctl daemon-reload >/dev/null 2>&1 || true
            systemctl enable sing-box >/dev/null 2>&1 || true
            ;;
        openrc)
            [ -f "$SERVICE_FILE" ] && return 0
            touch "$LOG_FILE" 2>/dev/null || true
            cat > "$SERVICE_FILE" << EOF
#!/sbin/openrc-run

description="sing-box service"
export GOMEMLIMIT="${mem_mib}MiB"
command="${SINGBOX_BIN}"
command_args="run -c ${CONFIG_FILE}"
supervisor="supervise-daemon"
respawn_delay=3
respawn_max=0
pidfile="${PID_FILE}"
output_log="${LOG_FILE}"
error_log="${LOG_FILE}"

start_pre() {
    checkpath -d -m 0700 ${RUNTIME_DIR}
}

depend() {
    need net
    after firewall
}
EOF
            chmod +x "$SERVICE_FILE"
            rc-update add sing-box default >/dev/null 2>&1 || true
            ;;
        direct)
            mkdir -p "$RUNTIME_DIR" 2>/dev/null || true
            chmod 700 "$RUNTIME_DIR" 2>/dev/null || true
            touch "$LOG_FILE" 2>/dev/null || true
            ;;
    esac
}

_service_action() {
    local action="$1"
    [ -z "$INIT_SYSTEM" ] && _detect_init_system
    if [ ! -x "$SINGBOX_BIN" ]; then
        _error "sing-box 核心尚未安装，请先在主菜单 [9] 安装核心。"
        return 1
    fi
    if [[ "$action" == "start" || "$action" == "restart" ]]; then
        local chk_out
        if ! chk_out=$(_preflight_check_config "$CONFIG_FILE" 2>&1); then
            _error "配置校验失败，拒绝启动服务："
            echo "$chk_out" >&2
            return 1
        fi
        _ensure_service_file
    fi

    case "$INIT_SYSTEM" in
        systemd)
            if [ "$action" = "status" ]; then
                systemctl status sing-box --no-pager -l
                return $?
            fi
            [[ "$action" == "start" || "$action" == "restart" ]] && systemctl reset-failed sing-box >/dev/null 2>&1 || true
            systemctl "$action" sing-box 9>&- || return 1
            if [[ "$action" == "start" || "$action" == "restart" ]]; then
                sleep 1
                systemctl is-active --quiet sing-box
                return $?
            fi
            ;;
        openrc)
            if [ "$action" = "status" ]; then
                rc-service sing-box status
                return $?
            fi
            rc-service sing-box "$action" 9>&- || return 1
            if [[ "$action" == "start" || "$action" == "restart" ]]; then
                sleep 1
                rc-service sing-box status 2>/dev/null | grep -qi "started"
                return $?
            fi
            ;;
        direct)
            mkdir -p "$RUNTIME_DIR" 2>/dev/null && chmod 700 "$RUNTIME_DIR" 2>/dev/null || true
            case "$action" in
                start)
                    if _is_service_running; then return 0; fi
                    rm -f "$PID_FILE"
                    local mem_mib run_args=(-c "$CONFIG_FILE")
                    mem_mib=$(_calc_gomemlimit_mib)
                    [ -s "$RELAY_CONFIG_FILE" ] && run_args+=(-c "$RELAY_CONFIG_FILE")
                    nohup env GOMEMLIMIT="${mem_mib}MiB" "$SINGBOX_BIN" run "${run_args[@]}" >> "$LOG_FILE" 2>&1 9>&- &
                    echo $! > "$PID_FILE"
                    chmod 600 "$PID_FILE" 2>/dev/null || true
                    sleep 1
                    _is_service_running || { rm -f "$PID_FILE"; return 1; }
                    ;;
                stop)
                    if [ -s "$PID_FILE" ]; then
                        local pid
                        pid=$(cat "$PID_FILE" 2>/dev/null)
                        _is_pid_singbox "$pid" && kill "$pid" 2>/dev/null || true
                    fi
                    rm -f "$PID_FILE"
                    ;;
                restart)
                    _service_action stop
                    sleep 1
                    _service_action start
                    ;;
                status)
                    if _is_service_running; then
                        _success "sing-box (direct 模式) 运行中，PID: $(cat "$PID_FILE")"
                    else
                        _warn "sing-box (direct 模式) 未运行"
                        return 1
                    fi
                    ;;
            esac
            ;;
    esac
}

# --- 多协议第三方落地节点通用自动解析器 (支持 SS/SS2022/VLESS/Trojan/VMess/HY2/TUIC/AnyTLS/SOCKS5/HTTP/JSON) ---
PARSED_OUTBOUND_JSON=""
PARSED_OUTBOUND_NAME=""
PARSED_OUTBOUND_PROTO=""
PARSED_OUTBOUND_HOST=""
PARSED_OUTBOUND_PORT=""

_parse_any_outbound_uri() {
    local raw_input="$1" tag="${2:-out-proxy}"
    raw_input=$(printf '%s' "$raw_input" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
    PARSED_OUTBOUND_JSON=""
    PARSED_OUTBOUND_NAME=""
    PARSED_OUTBOUND_PROTO=""
    PARSED_OUTBOUND_HOST=""
    PARSED_OUTBOUND_PORT=""

    [ -n "$raw_input" ] || { _error "节点链接为空"; return 1; }

    # 0. 原生 sing-box Outbound JSON 对象直导
    if [[ "$raw_input" == \{*\} ]]; then
        if ! jq -e 'type == "object" and (.type | type == "string")' <<< "$raw_input" >/dev/null 2>&1; then
            _error "输入的 JSON 不是合法的 sing-box outbound 对象。"
            return 1
        fi
        PARSED_OUTBOUND_PROTO=$(jq -r '.type' <<< "$raw_input")
        PARSED_OUTBOUND_NAME=$(jq -r '.tag // .type' <<< "$raw_input")
        PARSED_OUTBOUND_HOST=$(jq -r '.server // "custom-json"' <<< "$raw_input")
        PARSED_OUTBOUND_PORT=$(jq -r '.server_port // 0' <<< "$raw_input")
        PARSED_OUTBOUND_JSON=$(jq -c --arg t "$tag" '.tag = $t' <<< "$raw_input")
        return 0
    fi

    # 提取 #备注名
    local main_part="$raw_input" remark=""
    if [[ "$raw_input" == *#* ]]; then
        main_part="${raw_input%%#*}"
        remark=$(_url_decode "${raw_input#*#}")
    fi

    # 1. Shadowsocks / Shadowsocks-2022 (ss://...)
    if [[ "$main_part" == ss://* ]]; then
        local body="${main_part#ss://}" query="" userinfo="" endpoint="" decoded="" method="" pass=""
        if [[ "$body" == *\?* ]]; then
            query="${body#*\?}"
            body="${body%%\?*}"
        fi
        if [[ "${query,,}" == *"plugin="* ]]; then
            _error "暂不支持带 obfs/v2ray-plugin 插件的旧式 SS 链接，请使用纯 SS / SS2022 或其他协议。"
            return 1
        fi
        if [[ "$body" == *@* ]]; then
            userinfo="${body%@*}"
            endpoint="${body##*@}"
            endpoint="${endpoint%/}"
            local u_dec
            u_dec=$(_url_decode "$userinfo")
            if [[ "$u_dec" == *:* ]]; then
                decoded="$u_dec"
            else
                decoded=$(_b64_decode_safe "$u_dec") || { _error "SS 凭据 Base64 解码失败"; return 1; }
            fi
        else
            decoded=$(_b64_decode_safe "${body%/}") || { _error "SS 链接 Base64 解码失败"; return 1; }
            [[ "$decoded" == *@* ]] || { _error "SS 链接缺少 @主机:端口"; return 1; }
            endpoint="${decoded##*@}"
            decoded="${decoded%@*}"
        fi
        [[ "$decoded" == *:* ]] || { _error "SS 链接缺少 加密方式:密码"; return 1; }
        method="${decoded%%:*}"
        pass="${decoded#*:}"
        _split_host_port "$endpoint" || { _error "SS 服务器地址或端口无效: ${endpoint}"; return 1; }
        PARSED_OUTBOUND_PROTO="shadowsocks"
        PARSED_OUTBOUND_HOST="$PARSED_HOST"
        PARSED_OUTBOUND_PORT="$PARSED_PORT"
        PARSED_OUTBOUND_NAME="${remark:-SS-${PARSED_PORT}}"
        PARSED_OUTBOUND_JSON=$(jq -cn \
            --arg tag "$tag" --arg srv "$PARSED_HOST" --argjson prt "$PARSED_PORT" \
            --arg m "$method" --arg pw "$pass" \
            '{type:"shadowsocks", tag:$tag, server:$srv, server_port:$prt, method:$m, password:$pw}')
        return 0
    fi

    # 2. VLESS (vless://uuid@host:port?...)
    if [[ "$main_part" == vless://* ]]; then
        local body="${main_part#vless://}" auth="" query="" uuid="" endpoint=""
        if [[ "$body" == *\?* ]]; then
            auth="${body%%\?*}"; query="${body#*\?}"
        else
            auth="$body"
        fi
        [[ "$auth" == *@* ]] || { _error "VLESS 链接格式错误"; return 1; }
        uuid=$(_url_decode "${auth%%@*}")
        endpoint="${auth#*@}"; endpoint="${endpoint%/}"
        _split_host_port "$endpoint" || { _error "VLESS 服务器地址或端口无效"; return 1; }
        _parse_uri_query "$query"

        local sec="${URI_Q[security]:-none}" net="${URI_Q[type]:-tcp}" flow="${URI_Q[flow]:-}"
        local sni="${URI_Q[sni]:-${URI_Q[servername]:-$PARSED_HOST}}"
        local fp="${URI_Q[fp]:-chrome}" pbk="${URI_Q[pbk]:-}" sid="${URI_Q[sid]:-}"
        local host_hdr="${URI_Q[host]:-$sni}" path="${URI_Q[path]:-/}" svc_name="${URI_Q[serviceName]:-}"
        local insec_raw="${URI_Q[insecure]:-${URI_Q[allowInsecure]:-0}}" insec="false"
        [[ "$insec_raw" == "1" || "$insec_raw" == "true" ]] && insec="true"

        if [ "$sec" = "reality" ] && [ -z "$pbk" ]; then
            _error "VLESS Reality 链接缺少公钥 pbk 参数。"
            return 1
        fi

        PARSED_OUTBOUND_PROTO="vless"
        PARSED_OUTBOUND_HOST="$PARSED_HOST"
        PARSED_OUTBOUND_PORT="$PARSED_PORT"
        PARSED_OUTBOUND_NAME="${remark:-VLESS-${PARSED_PORT}}"
        PARSED_OUTBOUND_JSON=$(jq -cn \
            --arg tag "$tag" --arg srv "$PARSED_HOST" --argjson prt "$PARSED_PORT" \
            --arg uuid "$uuid" --arg flow "$flow" --arg sec "$sec" --arg net "$net" \
            --arg sni "$sni" --arg fp "$fp" --arg pbk "$pbk" --arg sid "$sid" \
            --arg host "$host_hdr" --arg path "$path" --arg svc "$svc_name" \
            --argjson insec "$insec" '
            {type:"vless", tag:$tag, server:$srv, server_port:$prt, uuid:$uuid, network:"tcp"}
            + (if $flow != "" and $net == "tcp" then {flow:$flow} else {} end)
            + (if $sec == "reality" then {
                tls: {
                    enabled: true,
                    server_name: $sni,
                    utls: {enabled: true, fingerprint: $fp},
                    reality: {enabled: true, public_key: $pbk, short_id: $sid}
                }
              } elif $sec == "tls" then {
                tls: {
                    enabled: true,
                    server_name: $sni,
                    insecure: $insec,
                    utls: {enabled: true, fingerprint: $fp}
                }
              } else {} end)
            + (if $net == "ws" then {
                transport: {type:"ws", path:(if ($path|startswith("/")) then $path else ("/"+$path) end), headers:{Host:$host}}
              } elif $net == "grpc" then {
                transport: {type:"grpc", service_name:$svc}
              } elif $net == "httpupgrade" then {
                transport: {type:"httpupgrade", path:(if ($path|startswith("/")) then $path else ("/"+$path) end), host:$host}
              } else {} end)
        ')
        return 0
    fi

    # 3. Trojan (trojan://password@host:port?...)
    if [[ "$main_part" == trojan://* ]]; then
        local body="${main_part#trojan://}" auth="" query="" pass="" endpoint=""
        if [[ "$body" == *\?* ]]; then
            auth="${body%%\?*}"; query="${body#*\?}"
        else
            auth="$body"
        fi
        [[ "$auth" == *@* ]] || { _error "Trojan 链接格式错误"; return 1; }
        pass=$(_url_decode "${auth%%@*}")
        endpoint="${auth#*@}"; endpoint="${endpoint%/}"
        _split_host_port "$endpoint" || { _error "Trojan 服务器地址或端口无效"; return 1; }
        _parse_uri_query "$query"

        local sec="${URI_Q[security]:-tls}" net="${URI_Q[type]:-tcp}"
        local sni="${URI_Q[sni]:-${URI_Q[peer]:-${URI_Q[servername]:-$PARSED_HOST}}}"
        local fp="${URI_Q[fp]:-chrome}" pbk="${URI_Q[pbk]:-}" sid="${URI_Q[sid]:-}"
        local host_hdr="${URI_Q[host]:-$sni}" path="${URI_Q[path]:-/}" svc_name="${URI_Q[serviceName]:-}"
        local insec_raw="${URI_Q[insecure]:-${URI_Q[allowInsecure]:-0}}" insec="false"
        [[ "$insec_raw" == "1" || "$insec_raw" == "true" ]] && insec="true"

        PARSED_OUTBOUND_PROTO="trojan"
        PARSED_OUTBOUND_HOST="$PARSED_HOST"
        PARSED_OUTBOUND_PORT="$PARSED_PORT"
        PARSED_OUTBOUND_NAME="${remark:-Trojan-${PARSED_PORT}}"
        PARSED_OUTBOUND_JSON=$(jq -cn \
            --arg tag "$tag" --arg srv "$PARSED_HOST" --argjson prt "$PARSED_PORT" \
            --arg pw "$pass" --arg sec "$sec" --arg net "$net" \
            --arg sni "$sni" --arg fp "$fp" --arg pbk "$pbk" --arg sid "$sid" \
            --arg host "$host_hdr" --arg path "$path" --arg svc "$svc_name" \
            --argjson insec "$insec" '
            {type:"trojan", tag:$tag, server:$srv, server_port:$prt, password:$pw}
            + (if $sec == "reality" then {
                tls: {
                    enabled: true,
                    server_name: $sni,
                    utls: {enabled: true, fingerprint: $fp},
                    reality: {enabled: true, public_key: $pbk, short_id: $sid}
                }
              } elif $sec != "none" then {
                tls: {
                    enabled: true,
                    server_name: $sni,
                    insecure: $insec,
                    utls: {enabled: true, fingerprint: $fp}
                }
              } else {} end)
            + (if $net == "ws" then {
                transport: {type:"ws", path:(if ($path|startswith("/")) then $path else ("/"+$path) end), headers:{Host:$host}}
              } elif $net == "grpc" then {
                transport: {type:"grpc", service_name:$svc}
              } else {} end)
        ')
        return 0
    fi

    # 4. VMess (vmess://base64_json)
    if [[ "$main_part" == vmess://* ]]; then
        local b64="${main_part#vmess://}" vjson
        vjson=$(_b64_decode_safe "$b64") || { _error "VMess Base64 解码失败"; return 1; }
        jq -e 'type == "object" and (.add != null) and (.port != null) and (.id != null)' <<< "$vjson" >/dev/null 2>&1 || {
            _error "VMess JSON 字段不完整 (需包含 add/port/id)"
            return 1
        }
        PARSED_OUTBOUND_HOST=$(jq -r '.add' <<< "$vjson")
        PARSED_OUTBOUND_PORT=$(jq -r '.port | tonumber' <<< "$vjson")
        local ps_name
        ps_name=$(jq -r '.ps // empty' <<< "$vjson")
        PARSED_OUTBOUND_PROTO="vmess"
        PARSED_OUTBOUND_NAME="${remark:-${ps_name:-VMess-${PARSED_OUTBOUND_PORT}}}"
        PARSED_OUTBOUND_JSON=$(jq -c --arg tag "$tag" '
            (.port | tonumber) as $prt
            | ((.aid // 0) | tonumber) as $aid
            | (.scy // "auto") as $sec_cipher
            | (.net // "tcp") as $net
            | (.tls // "") as $tls_mode
            | (.sni // .host // .add) as $sni
            | (.host // $sni) as $whost
            | (.path // "/") as $wpath
            | {
                type: "vmess",
                tag: $tag,
                server: .add,
                server_port: $prt,
                uuid: .id,
                security: (if $sec_cipher == "" then "auto" else $sec_cipher end),
                alter_id: $aid
              }
            + (if $tls_mode == "tls" then {
                tls: {enabled: true, server_name: $sni, insecure: ((.allowInsecure // false) == true or (.allowInsecure // 0) == 1)}
              } else {} end)
            + (if $net == "ws" then {
                transport: {type: "ws", path: (if ($wpath|startswith("/")) then $wpath else ("/"+$wpath) end), headers: (if $whost != "" then {Host: $whost} else {} end)}
              } elif $net == "grpc" then {
                transport: {type: "grpc", service_name: (.path // "")}
              } else {} end)
        ' <<< "$vjson")
        return 0
    fi

    # 5. Hysteria2 (hysteria2:// or hy2://)
    if [[ "$main_part" == hysteria2://* || "$main_part" == hy2://* ]]; then
        local body="${main_part#*://}" auth="" query="" pass="" endpoint=""
        if [[ "$body" == *\?* ]]; then
            auth="${body%%\?*}"; query="${body#*\?}"
        else
            auth="$body"
        fi
        [[ "$auth" == *@* ]] || { _error "Hysteria2 链接格式错误"; return 1; }
        pass=$(_url_decode "${auth%%@*}")
        endpoint="${auth#*@}"; endpoint="${endpoint%/}"
        _split_host_port "$endpoint" || { _error "Hysteria2 服务器地址或端口无效"; return 1; }
        _parse_uri_query "$query"

        local sni="${URI_Q[sni]:-${URI_Q[peer]:-$PARSED_HOST}}"
        local obfs="${URI_Q[obfs]:-}" obfs_pw="${URI_Q[obfs-password]:-}"
        local insec_raw="${URI_Q[insecure]:-${URI_Q[allowInsecure]:-0}}" insec="false"
        [[ "$insec_raw" == "1" || "$insec_raw" == "true" ]] && insec="true"

        PARSED_OUTBOUND_PROTO="hysteria2"
        PARSED_OUTBOUND_HOST="$PARSED_HOST"
        PARSED_OUTBOUND_PORT="$PARSED_PORT"
        PARSED_OUTBOUND_NAME="${remark:-HY2-${PARSED_PORT}}"
        PARSED_OUTBOUND_JSON=$(jq -cn \
            --arg tag "$tag" --arg srv "$PARSED_HOST" --argjson prt "$PARSED_PORT" \
            --arg pw "$pass" --arg sni "$sni" --arg obfs "$obfs" --arg opw "$obfs_pw" \
            --argjson insec "$insec" '
            {
                type: "hysteria2",
                tag: $tag,
                server: $srv,
                server_port: $prt,
                password: $pw,
                tls: {enabled: true, server_name: $sni, insecure: $insec}
            }
            + (if $obfs == "salamander" and $opw != "" then {obfs: {type: "salamander", password: $opw}} else {} end)
        ')
        return 0
    fi

    # 6. TUIC v5 (tuic://uuid:password@host:port?...)
    if [[ "$main_part" == tuic://* ]]; then
        local body="${main_part#tuic://}" auth="" query="" creds="" uuid="" pass="" endpoint=""
        if [[ "$body" == *\?* ]]; then
            auth="${body%%\?*}"; query="${body#*\?}"
        else
            auth="$body"
        fi
        [[ "$auth" == *@* ]] || { _error "TUIC 链接格式错误"; return 1; }
        creds="${auth%%@*}"
        endpoint="${auth#*@}"; endpoint="${endpoint%/}"
        [[ "$creds" == *:* ]] || { _error "TUIC 链接需包含 uuid:password"; return 1; }
        uuid=$(_url_decode "${creds%%:*}")
        pass=$(_url_decode "${creds#*:}")
        _split_host_port "$endpoint" || { _error "TUIC 服务器地址或端口无效"; return 1; }
        _parse_uri_query "$query"

        local sni="${URI_Q[sni]:-$PARSED_HOST}"
        local cc="${URI_Q[congestion_control]:-bbr}"
        local udp_mode="${URI_Q[udp_relay_mode]:-native}"
        local insec_raw="${URI_Q[insecure]:-${URI_Q[allowInsecure]:-0}}" insec="false"
        [[ "$insec_raw" == "1" || "$insec_raw" == "true" ]] && insec="true"

        PARSED_OUTBOUND_PROTO="tuic"
        PARSED_OUTBOUND_HOST="$PARSED_HOST"
        PARSED_OUTBOUND_PORT="$PARSED_PORT"
        PARSED_OUTBOUND_NAME="${remark:-TUIC-${PARSED_PORT}}"
        PARSED_OUTBOUND_JSON=$(jq -cn \
            --arg tag "$tag" --arg srv "$PARSED_HOST" --argjson prt "$PARSED_PORT" \
            --arg uuid "$uuid" --arg pw "$pass" --arg sni "$sni" --arg cc "$cc" \
            --arg um "$udp_mode" --argjson insec "$insec" '
            {
                type: "tuic",
                tag: $tag,
                server: $srv,
                server_port: $prt,
                uuid: $uuid,
                password: $pw,
                congestion_control: $cc,
                udp_relay_mode: $um,
                tls: {enabled: true, server_name: $sni, alpn: ["h3"], insecure: $insec}
            }
        ')
        return 0
    fi

    # 7. AnyTLS (anytls://password@host:port?...)
    if [[ "$main_part" == anytls://* ]]; then
        local body="${main_part#anytls://}" auth="" query="" pass="" endpoint=""
        if [[ "$body" == *\?* ]]; then
            auth="${body%%\?*}"; query="${body#*\?}"
        else
            auth="$body"
        fi
        [[ "$auth" == *@* ]] || { _error "AnyTLS 链接格式错误"; return 1; }
        pass=$(_url_decode "${auth%%@*}")
        endpoint="${auth#*@}"; endpoint="${endpoint%/}"
        _split_host_port "$endpoint" || { _error "AnyTLS 服务器地址或端口无效"; return 1; }
        _parse_uri_query "$query"

        local sni="${URI_Q[sni]:-${URI_Q[peer]:-$PARSED_HOST}}"
        local fp="${URI_Q[fp]:-chrome}"
        local insec_raw="${URI_Q[insecure]:-${URI_Q[allowInsecure]:-0}}" insec="false"
        [[ "$insec_raw" == "1" || "$insec_raw" == "true" ]] && insec="true"

        PARSED_OUTBOUND_PROTO="anytls"
        PARSED_OUTBOUND_HOST="$PARSED_HOST"
        PARSED_OUTBOUND_PORT="$PARSED_PORT"
        PARSED_OUTBOUND_NAME="${remark:-AnyTLS-${PARSED_PORT}}"
        PARSED_OUTBOUND_JSON=$(jq -cn \
            --arg tag "$tag" --arg srv "$PARSED_HOST" --argjson prt "$PARSED_PORT" \
            --arg pw "$pass" --arg sni "$sni" --arg fp "$fp" --argjson insec "$insec" '
            {
                type: "anytls",
                tag: $tag,
                server: $srv,
                server_port: $prt,
                password: $pw,
                tls: {enabled: true, server_name: $sni, insecure: $insec, utls: {enabled: true, fingerprint: $fp}}
            }
        ')
        return 0
    fi

    # 8. SOCKS5 (socks5:// or socks:// or socks5h://)
    if [[ "$main_part" == socks5://* || "$main_part" == socks://* || "$main_part" == socks5h://* ]]; then
        local body="${main_part#*://}" user="" pass="" endpoint=""
        body="${body%%\?*}"
        if [[ "$body" == *@* ]]; then
            local ui="${body%@*}"
            endpoint="${body##*@}"
            if [[ "$ui" == *:* ]]; then
                user=$(_url_decode "${ui%%:*}")
                pass=$(_url_decode "${ui#*:}")
            else
                local dec_ui
                dec_ui=$(_b64_decode_safe "$ui" 2>/dev/null || true)
                if [[ "$dec_ui" == *:* ]]; then
                    user="${dec_ui%%:*}"; pass="${dec_ui#*:}"
                else
                    user=$(_url_decode "$ui")
                fi
            fi
        else
            endpoint="$body"
        fi
        endpoint="${endpoint%/}"
        _split_host_port "$endpoint" || { _error "SOCKS5 地址或端口无效"; return 1; }
        PARSED_OUTBOUND_PROTO="socks"
        PARSED_OUTBOUND_HOST="$PARSED_HOST"
        PARSED_OUTBOUND_PORT="$PARSED_PORT"
        PARSED_OUTBOUND_NAME="${remark:-SOCKS5-${PARSED_PORT}}"
        PARSED_OUTBOUND_JSON=$(jq -cn \
            --arg tag "$tag" --arg srv "$PARSED_HOST" --argjson prt "$PARSED_PORT" \
            --arg u "$user" --arg p "$pass" '
            {type:"socks", tag:$tag, server:$srv, server_port:$prt, version:"5"}
            + (if $u != "" or $p != "" then {username:$u, password:$p} else {} end)
        ')
        return 0
    fi

    # 9. HTTP / HTTPS 代理链接 或 家宽常见 host:port:user:pass 格式
    if [[ "$main_part" == http://* || "$main_part" == https://* ]] || [[ "$main_part" =~ ^[^:/]+:[0-9]+:[^:]+:.+$ ]]; then
        local use_tls="false" body="$main_part" user="" pass="" endpoint="" query=""
        if [[ "$main_part" == https://* ]]; then
            use_tls="true"; body="${main_part#https://}"
        elif [[ "$main_part" == http://* ]]; then
            use_tls="false"; body="${main_part#http://}"
        else
            IFS=':' read -r h_part p_part user pass <<< "$main_part"
            body="${h_part}:${p_part}"
        fi
        if [[ "$body" == *\?* ]]; then
            query="${body#*\?}"; body="${body%%\?*}"
        fi
        if [[ "$body" == *@* ]]; then
            local ui="${body%@*}"
            endpoint="${body##*@}"
            user=$(_url_decode "${ui%%:*}")
            [[ "$ui" == *:* ]] && pass=$(_url_decode "${ui#*:}")
        else
            endpoint="$body"
        fi
        endpoint="${endpoint%/}"
        _split_host_port "$endpoint" || { _error "HTTP/HTTPS 代理地址或端口无效"; return 1; }
        _parse_uri_query "$query"
        local sni="${URI_Q[sni]:-$PARSED_HOST}"
        local insec_raw="${URI_Q[insecure]:-0}" insec="false"
        [[ "$insec_raw" == "1" || "$insec_raw" == "true" ]] && insec="true"

        PARSED_OUTBOUND_PROTO="http"
        PARSED_OUTBOUND_HOST="$PARSED_HOST"
        PARSED_OUTBOUND_PORT="$PARSED_PORT"
        PARSED_OUTBOUND_NAME="${remark:-HTTP-${PARSED_PORT}}"
        PARSED_OUTBOUND_JSON=$(jq -cn \
            --arg tag "$tag" --arg srv "$PARSED_HOST" --argjson prt "$PARSED_PORT" \
            --arg u "$user" --arg p "$pass" --arg sni "$sni" \
            --argjson tls "$use_tls" --argjson insec "$insec" '
            {type:"http", tag:$tag, server:$srv, server_port:$prt}
            + (if $u != "" or $p != "" then {username:$u, password:$p} else {} end)
            + (if $tls then {tls:{enabled:true, server_name:$sni, insecure:$insec}} else {} end)
        ')
        return 0
    fi

    _error "未能识别的链接协议（支持 ss:// vless:// trojan:// vmess:// hy2:// tuic:// anytls:// socks5:// http(s):// host:port:user:pass 或 JSON）。"
    return 1
}

# --- 出口连通性与落地 IP 实测（拉起临时本地实例，零污染现网配置） ---
_test_outbound_connectivity() {
    local target_tag="$1"
    if [ ! -x "$SINGBOX_BIN" ]; then
        _error "sing-box 核心未安装，无法执行连通性实测。"
        return 1
    fi

    local test_port tmp_cfg tmp_pid="" trace_out="" start_ms end_ms elapsed_ms=""
    test_port=$(_find_ephemeral_local_port)
    tmp_cfg=$(mktemp /tmp/sbn-test.XXXXXX.json) || return 1

    # 基于当前状态生成仅监听 127.0.0.1:test_port 且 final 指向 target_tag 的隔离测试配置
    if ! _compile_config_to_file "$STATE_FILE" "$CONFIG_FILE" "$tmp_cfg"; then
        _error "生成测试配置失败。"
        rm -f "$tmp_cfg"
        return 1
    fi

    local mod_cfg
    mod_cfg=$(mktemp /tmp/sbn-test-mod.XXXXXX.json)
    if ! jq --arg target "$target_tag" --argjson tp "$test_port" '
        .inbounds = [{type: "mixed", tag: "test-mixed-in", listen: "127.0.0.1", listen_port: $tp}]
        | .route.rules = []
        | del(.route.rule_set)
        | .route.final = $target
        | del(.experimental)
        | del(.ntp)
    ' "$tmp_cfg" > "$mod_cfg"; then
        rm -f "$tmp_cfg" "$mod_cfg"
        return 1
    fi
    mv -f "$mod_cfg" "$tmp_cfg"

    if ! "$SINGBOX_BIN" check -c "$tmp_cfg" >/dev/null 2>&1; then
        _error "目标出口 [${target_tag}] 配置语法检查未通过。"
        rm -f "$tmp_cfg"
        return 1
    fi

    _info "正在通过本地临时通道 (127.0.0.1:${test_port}) 探测出口 [${target_tag}] 连通性..."
    "$SINGBOX_BIN" run -c "$tmp_cfg" >/dev/null 2>&1 9>&- &
    tmp_pid=$!
    sleep 0.8

    if ! kill -0 "$tmp_pid" 2>/dev/null; then
        _error "临时测试进程启动失败，请检查出口参数。"
        rm -f "$tmp_cfg"
        return 1
    fi

    start_ms=$(date +%s%3N 2>/dev/null || echo 0)
    trace_out=$(curl -fsSL -x "socks5h://127.0.0.1:${test_port}" --max-time 8 "https://cloudflare.com/cdn-cgi/trace" 2>/dev/null \
        || curl -fsSL -x "socks5h://127.0.0.1:${test_port}" --max-time 8 "https://www.cloudflare.com/cdn-cgi/trace" 2>/dev/null || true)
    end_ms=$(date +%s%3N 2>/dev/null || echo 0)

    kill "$tmp_pid" 2>/dev/null || true
    wait "$tmp_pid" 2>/dev/null || true
    rm -f "$tmp_cfg"

    if [ -z "$trace_out" ]; then
        _error "出口 [${target_tag}] 连接超时或无法访问外网，请检查节点地址、端口、密钥或防火墙。"
        return 1
    fi

    local exit_ip exit_loc exit_warp
    exit_ip=$(awk -F= '/^ip=/{print $2; exit}' <<< "$trace_out")
    exit_loc=$(awk -F= '/^loc=/{print $2; exit}' <<< "$trace_out")
    exit_warp=$(awk -F= '/^warp=/{print $2; exit}' <<< "$trace_out")
    if [[ "$start_ms" =~ ^[0-9]+$ && "$end_ms" =~ ^[0-9]+$ ]] && (( end_ms > start_ms )); then
        elapsed_ms=" | 往返耗时: $((end_ms - start_ms)) ms"
    fi

    _success "出口 [${target_tag}] 连通正常！"
    echo -e "    落地 IP (脱敏) : ${GREEN}$(_mask_addr "$exit_ip")${NC}"
    echo -e "    识别地区 (LOC) : ${CYAN}${exit_loc:-未知}${NC}  |  WARP 标记: ${CYAN}${exit_warp:-off}${NC}${elapsed_ms}"
    return 0
}

# --- Cloudflare WARP 原生注册与管理（基于 sing-box generate wg-keypair，零第三方二进制依赖） ---
_generate_wg_keypair() {
    if [ -x "$SINGBOX_BIN" ]; then
        local out priv pub
        out=$("$SINGBOX_BIN" generate wg-keypair 2>/dev/null) || return 1
        priv=$(awk '/PrivateKey/ {print $2}' <<< "$out")
        pub=$(awk '/PublicKey/ {print $2}' <<< "$out")
        [ -n "$priv" ] && [ -n "$pub" ] && { printf '%s\n%s\n' "$priv" "$pub"; return 0; }
    fi
    if command -v wg >/dev/null 2>&1; then
        local priv pub
        priv=$(wg genkey)
        pub=$(printf '%s' "$priv" | wg pubkey)
        [ -n "$priv" ] && [ -n "$pub" ] && { printf '%s\n%s\n' "$priv" "$pub"; return 0; }
    fi
    return 1
}

_decode_warp_client_id_to_reserved() {
    local cid="$1"
    if [ -z "$cid" ] || [ "$cid" = "null" ]; then
        echo "[0,0,0]"
        return 0
    fi
    local nums
    nums=$(_b64_decode_safe "$cid" | od -An -tu1 2>/dev/null | awk '{for(i=1;i<=NF;i++) printf "%s%s", $i, (i<NF?",":"")}')
    if [[ "$nums" =~ ^[0-9]+,[0-9]+,[0-9]+$ ]]; then
        echo "[${nums}]"
    else
        echo "[0,0,0]"
    fi
}

_warp_auto_register() {
    if [ ! -x "$SINGBOX_BIN" ] && ! command -v wg >/dev/null 2>&1; then
        _error "请先安装 sing-box 核心（用于原生生成 WireGuard 密钥对）。"
        return 1
    fi

    _info "正在生成本地 WireGuard 密钥对并向 Cloudflare 官方接口申请免费 WARP 账户..."
    local kp priv pub tos install_id fcm_token resp
    kp=$(_generate_wg_keypair) || { _error "生成 WireGuard 密钥对失败。"; return 1; }
    priv=$(sed -n '1p' <<< "$kp")
    pub=$(sed -n '2p' <<< "$kp")
    tos=$(date -u +%Y-%m-%dT%H:%M:%S.000Z)
    install_id=$(LC_ALL=C tr -dc 'A-Za-z0-9' </dev/urandom 2>/dev/null | head -c 22 || echo "sbn$(date +%s)abcdef123")
    fcm_token="${install_id}:APA91b$(LC_ALL=C tr -dc 'A-Za-z0-9' </dev/urandom 2>/dev/null | head -c 134 || echo "token")"

    local payload
    payload=$(jq -cn --arg k "$pub" --arg iid "$install_id" --arg fcm "$fcm_token" --arg tos "$tos" \
        '{key:$k, install_id:$iid, fcm_token:$fcm, tos:$tos, type:"Android", locale:"en_US"}')

    resp=$(curl -fsSL --max-time 12 -X POST "https://api.cloudflareclient.com/v0a2158/reg" \
        -H "Content-Type: application/json" \
        -H "Accept: application/json" \
        -H "User-Agent: okhttp/3.12.1" \
        --data "$payload" 2>/dev/null || true)

    if [ -z "$resp" ] || ! jq -e '(.result.config // .config).interface.addresses.v6 != null' <<< "$resp" >/dev/null 2>&1; then
        _error "向 api.cloudflareclient.com 注册 WARP 失败（可能当前机器 IP 被 CF 限流或网络不通），您也可以选择手动导入已有 WARP 参数。"
        return 1
    fi

    local v4 v6 peer_pub cid reserved_json ep_host
    v4=$(jq -r '(.result.config // .config).interface.addresses.v4 // "172.16.0.2"' <<< "$resp")
    v6=$(jq -r '(.result.config // .config).interface.addresses.v6' <<< "$resp")
    peer_pub=$(jq -r '(.result.config // .config).peers[0].public_key // "bmXOC+F1FxEMF9dyiK2H5/1SUtzH0JuVo51h2wPfgyo="' <<< "$resp")
    ep_host=$(jq -r '(.result.config // .config).peers[0].endpoint.host // "engage.cloudflareclient.com"' <<< "$resp")
    ep_host="${ep_host%:*}"
    [ -z "$ep_host" ] && ep_host="engage.cloudflareclient.com"
    cid=$(jq -r '(.result.config // .config).client_id // (.result.config // .config).client_reserved // empty' <<< "$resp")
    reserved_json=$(_decode_warp_client_id_to_reserved "$cid")

    # 若宿主机仅有 IPv6 出站，自动选择 IPv6 解析策略连接 WARP Endpoint
    local ep_strat="prefer_ipv4"
    _detect_public_ips
    if [ -z "$CACHED_IPV4" ] && [ -n "$CACHED_IPV6" ]; then
        ep_strat="ipv6_only"
    fi

    local tmp_st
    tmp_st=$(mktemp)
    jq --arg priv "$priv" --arg pub "$pub" --arg ppub "$peer_pub" \
       --arg v4 "$v4" --arg v6 "$v6" --arg eph "$ep_host" \
       --arg epst "$ep_strat" --argjson res "$reserved_json" '
        .warp = (.warp // {}) * {
            enabled: true,
            tag: "warp-out",
            endpoint_host: $eph,
            endpoint_port: 2408,
            mtu: (.warp.mtu // 1280),
            private_key: $priv,
            public_key: $pub,
            peer_public_key: $ppub,
            v4: $v4,
            v6: $v6,
            reserved: $res,
            endpoint_strategy: $epst
        }
    ' "$STATE_FILE" > "$tmp_st"

    if _apply_state_transaction "$tmp_st" "warp_register"; then
        rm -f "$tmp_st"
        _success "Cloudflare WARP 账号注册并启用成功！现在可在【分流规则管理】中随时选择 [warp-out] 作为分流出口。"
        echo -e "    内网地址 : ${CYAN}${v4}/32${NC} , ${CYAN}$(_mask_addr "$v6")/128${NC}"
        echo -e "    Reserved : ${CYAN}${reserved_json}${NC}  |  Endpoint: ${CYAN}${ep_host}:2408${NC}"
        return 0
    fi
    rm -f "$tmp_st"
    return 1
}

# --- 域名输入清洗与归类解析（支持普通后缀域名、full:精确域名、keyword:关键字、ip:CIDR、注释忽略） ---
_parse_domain_lines_to_json() {
    # 从 stdin 读取多行/空格/逗号分隔的条目，输出 {domains:[], full_domains:[], domain_keywords:[], ip_cidrs:[]}
    tr ',;\r' '\n\n ' | awk '
    {
        gsub(/^[[:space:]]+|[[:space:]]+$/, "", $0)
        sub(/#.*/, "", $0)
        gsub(/^[[:space:]]+|[[:space:]]+$/, "", $0)
        if ($0 == "") next
        n = split($0, parts, /[[:space:]]+/)
        for (i = 1; i <= n; i++) {
            item = tolower(parts[i])
            if (item == "") continue
            # 去除常见 URL 协议与路径包裹
            if (item ~ /^https?:\/\//) {
                sub(/^https?:\/\//, "", item)
                sub(/\/.*/, "", item)
                sub(/:[0-9]+$/, "", item)
            }
            if (item ~ /^ip:/ || item ~ /^ip-cidr:/) {
                sub(/^ip(-cidr)?:/, "", item)
                if (item ~ /^[0-9a-fA-F:.]+\/[0-9]+$/) print "IP\t" item
                continue
            }
            if (item ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+\/[0-9]+$/ || (item ~ /:/ && item ~ /\/[0-9]+$/)) {
                print "IP\t" item
                continue
            }
            if (item ~ /^keyword:/ || item ~ /^domain-keyword:/) {
                sub(/^(domain-)?keyword:/, "", item)
                if (item != "") print "KW\t" item
                continue
            }
            if (item ~ /^full:/) {
                sub(/^full:/, "", item)
                if (item ~ /^[a-z0-9.-]+\.[a-z0-9-]+$/) print "FULL\t" item
                continue
            }
            sub(/^(domain(-suffix)?:|\+\.|\*\.)/, "", item)
            sub(/^\./, "", item)
            sub(/\.$/, "", item)
            if (item ~ /^[a-z0-9]([a-z0-9.-]*[a-z0-9])?\.[a-z0-9-]+$/) {
                print "SUFFIX\t" item
            }
        }
    }' | jq -Rn '
        [inputs | split("\t") | select(length == 2)] as $rows
        | {
            domains: ([$rows[] | select(.[0] == "SUFFIX") | .[1]] | unique),
            full_domains: ([$rows[] | select(.[0] == "FULL") | .[1]] | unique),
            domain_keywords: ([$rows[] | select(.[0] == "KW") | .[1]] | unique),
            ip_cidrs: ([$rows[] | select(.[0] == "IP") | .[1]] | unique)
          }
    '
}

# --- 核心安装/更新与自签证书工具 ---
_generate_self_signed_cert() {
    local sni="${1:-www.bing.com}" cert_out="$2" key_out="$3"
    mkdir -p "$(dirname "$cert_out")" || return 1
    if [ -x "$SINGBOX_BIN" ] && "$SINGBOX_BIN" generate tls-keypair --help >/dev/null 2>&1; then
        local pem
        pem=$("$SINGBOX_BIN" generate tls-keypair "$sni" -m 120 2>/dev/null) || return 1
        awk '/-----BEGIN PRIVATE KEY-----/,/-----END PRIVATE KEY-----/' <<< "$pem" > "$key_out"
        awk '/-----BEGIN CERTIFICATE-----/,/-----END CERTIFICATE-----/' <<< "$pem" > "$cert_out"
    elif command -v openssl >/dev/null 2>&1; then
        openssl req -x509 -nodes -newkey ec:<(openssl ecparam -name prime256v1) \
            -keyout "$key_out" -out "$cert_out" -subj "/CN=${sni}" -days 3650 >/dev/null 2>&1 || return 1
    else
        _error "无法生成自签证书：缺少 sing-box 核心或 openssl。"
        return 1
    fi
    chmod 600 "$key_out" "$cert_out" 2>/dev/null || true
    [ -s "$cert_out" ] && [ -s "$key_out" ]
}

_install_or_update_singbox_core() {
    _ensure_dependencies || return 1
    local arch uname_m libc_suffix=""
    uname_m=$(uname -m)
    case "$uname_m" in
        x86_64|amd64) arch="amd64" ;;
        aarch64|arm64) arch="arm64" ;;
        armv7l|armv7|armhf) arch="armv7" ;;
        *) _error "不支持的 CPU 架构: ${uname_m}"; return 1 ;;
    esac
    if [ -f /etc/alpine-release ]; then
        libc_suffix="-musl"
    fi

    _info "正在查询 SagerNet/sing-box 官方最新稳定版..."
    local rel_json tag ver asset_name dl_url tmp_dir
    rel_json=$(curl -fsSL --max-time 15 "https://api.github.com/repos/SagerNet/sing-box/releases/latest" 2>/dev/null || true)
    tag=$(jq -r '.tag_name // empty' <<< "$rel_json" 2>/dev/null)
    if [[ ! "$tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
        _error "获取官方最新稳定版版本号失败，请检查服务器访问 api.github.com 的网络连接。"
        return 1
    fi
    ver="${tag#v}"
    asset_name="sing-box-${ver}-linux-${arch}${libc_suffix}.tar.gz"
    dl_url=$(jq -r --arg an "$asset_name" '.assets[]? | select(.name == $an) | .browser_download_url' <<< "$rel_json")
    if [ -z "$dl_url" ]; then
        asset_name="sing-box-${ver}-linux-${arch}.tar.gz"
        dl_url=$(jq -r --arg an "$asset_name" '.assets[]? | select(.name == $an) | .browser_download_url' <<< "$rel_json")
    fi
    if [ -z "$dl_url" ]; then
        _error "未在发布 ${tag} 中找到匹配架构 (${arch}) 的安装包。"
        return 1
    fi

    if [ "$DRY_RUN" = "1" ]; then
        _info "[DRY-RUN] 拟下载并安装: ${dl_url}"
        return 0
    fi

    tmp_dir=$(mktemp -d /tmp/sbn-core.XXXXXX) || return 1
    _info "正在下载 ${asset_name} (${tag})..."
    if ! curl -fL --max-time 120 "$dl_url" -o "${tmp_dir}/sb.tar.gz"; then
        _error "下载 sing-box 核心压缩包失败。"
        rm -rf "$tmp_dir"
        return 1
    fi

    if ! tar -xzf "${tmp_dir}/sb.tar.gz" -C "$tmp_dir"; then
        _error "解压 sing-box 压缩包失败。"
        rm -rf "$tmp_dir"
        return 1
    fi

    local new_bin
    new_bin=$(find "$tmp_dir" -type f -name "sing-box" | head -n 1)
    if [ -z "$new_bin" ]; then
        _error "解压后未找到 sing-box 可执行文件。"
        rm -rf "$tmp_dir"
        return 1
    fi
    chmod 755 "$new_bin"
    if ! "$new_bin" version >/dev/null 2>&1; then
        _error "新下载的 sing-box 二进制无法在当前系统运行。"
        rm -rf "$tmp_dir"
        return 1
    fi

    # 若已有配置，先用新核心做兼容性预检，防止升级核心导致存量特殊协议（如 Biao-Box XHTTP）无法启动
    if [ -s "$CONFIG_FILE" ]; then
        local test_args=(-c "$CONFIG_FILE")
        _service_uses_relay_json && [ -s "$RELAY_CONFIG_FILE" ] && test_args+=(-c "$RELAY_CONFIG_FILE")
        local chk_err
        if ! chk_err=$("$new_bin" check "${test_args[@]}" 2>&1); then
            _error "新核心 (${tag}) 与当前已有配置文件不兼容（例如存量节点使用了非官方定制传输协议），已中止覆盖核心！"
            echo -e "  ${DIM}${chk_err}${NC}" >&2
            rm -rf "$tmp_dir"
            return 1
        fi
    fi

    local old_bak=""
    if [ -f "$SINGBOX_BIN" ]; then
        old_bak="${tmp_dir}/sing-box.old"
        cp -pf "$SINGBOX_BIN" "$old_bak"
    fi

    mkdir -p "$(dirname "$SINGBOX_BIN")"
    mv -f "$new_bin" "${SINGBOX_BIN}.new" && chmod 755 "${SINGBOX_BIN}.new" && mv -f "${SINGBOX_BIN}.new" "$SINGBOX_BIN"
    _init_state_and_config
    _ensure_service_file

    if _is_service_running || [ "$(jq '.inbounds | length' "$CONFIG_FILE" 2>/dev/null || echo 0)" -gt 0 ]; then
        if ! _service_action restart; then
            _error "更新核心后服务启动失败，正在回滚旧版核心..."
            [ -n "$old_bak" ] && [ -f "$old_bak" ] && mv -f "$old_bak" "$SINGBOX_BIN" && _service_action restart || true
            rm -rf "$tmp_dir"
            return 1
        fi
    fi

    rm -rf "$tmp_dir"
    _success "sing-box 核心已成功安装/更新至 $( "$SINGBOX_BIN" version 2>/dev/null | head -n1 | awk '{print $3}' )！"
    return 0
}

# --- 入站节点管理 (添加 / 分享链接与 Clash 导出 / 修改 / 删除) ---
_prompt_client_address_and_ports() {
    local proto_net="${1:-tcp}"
    SELECTED_CLIENT_HOST=""
    SELECTED_LISTEN_PORT=""
    SELECTED_EXT_PORT=""

    _detect_public_ips
    echo ""
    echo -e "  ${CYAN}请选择客户端连接本机的地址（NAT 双栈机器可按需选择 IPv6 或 IPv4）：${NC}"
    [ -n "$CACHED_IPV4" ] && echo -e "    ${GREEN}[1]${NC} 本机公网 IPv4 : ${CACHED_IPV4}"
    [ -n "$CACHED_IPV6" ] && echo -e "    ${GREEN}[2]${NC} 本机公网 IPv6 : ${CACHED_IPV6}"
    echo -e "    ${GREEN}[3]${NC} 手动输入域名或自定义公网 IP"

    local def_opt="3"
    [ -n "$CACHED_IPV6" ] && def_opt="2"
    [ -n "$CACHED_IPV4" ] && [ -z "$CACHED_IPV6" ] && def_opt="1"

    local addr_opt custom_h
    read -r -p "  请选择 [1-3] (默认 ${def_opt}): " addr_opt
    addr_opt="${addr_opt:-$def_opt}"
    case "$addr_opt" in
        1)
            if [ -n "$CACHED_IPV4" ]; then
                SELECTED_CLIENT_HOST="$CACHED_IPV4"
            else
                read -r -p "  未自动探测到 IPv4，请手动输入连接地址: " custom_h
                SELECTED_CLIENT_HOST="$custom_h"
            fi
            ;;
        2)
            if [ -n "$CACHED_IPV6" ]; then
                SELECTED_CLIENT_HOST="$CACHED_IPV6"
            else
                read -r -p "  未自动探测到 IPv6，请手动输入连接地址: " custom_h
                SELECTED_CLIENT_HOST="$custom_h"
            fi
            ;;
        *)
            read -r -p "  请输入客户端连接的域名或 IP 地址: " custom_h
            custom_h="${custom_h#[}"; custom_h="${custom_h%]}"
            SELECTED_CLIENT_HOST="$custom_h"
            ;;
    esac
    _is_valid_host "$SELECTED_CLIENT_HOST" || { _error "输入的连接地址格式无效。"; return 1; }

    local rand_p=$(( 20000 + (RANDOM % 35000) ))
    while _is_ssh_port "$rand_p"; do rand_p=$(( 20000 + (RANDOM % 35000) )); done

    while true; do
        local p_in
        read -r -p "  请输入本机监听端口 [1-65535] (回车随机 ${rand_p}): " p_in
        p_in="${p_in:-$rand_p}"
        if ! _is_valid_port "$p_in"; then
            _error "端口必须是 1-65535 之间的整数。"
            continue
        fi
        if _is_port_in_use "$p_in" "$proto_net"; then
            continue
        fi
        SELECTED_LISTEN_PORT="$p_in"
        break
    done

    local ext_in
    read -r -p "  NAT 外部映射端口 (若商家公网端口与本机一致请直接回车 [${SELECTED_LISTEN_PORT}]): " ext_in
    ext_in="${ext_in:-$SELECTED_LISTEN_PORT}"
    _is_valid_port "$ext_in" || { _error "外部映射端口无效。"; return 1; }
    SELECTED_EXT_PORT="$ext_in"
    return 0
}

_commit_new_inbound() {
    local inb_json="$1" meta_json="$2" tag="$3"
    local tmp_cfg tmp_st snap_dir chk_err

    tmp_cfg=$(mktemp)
    tmp_st=$(mktemp)
    jq --argjson nb "$inb_json" '.inbounds = ((.inbounds // []) | map(select(.tag != $nb.tag)) + [$nb])' "$CONFIG_FILE" > "$tmp_cfg" || {
        rm -f "$tmp_cfg" "$tmp_st"; return 1
    }
    jq --arg t "$tag" --argjson m "$meta_json" '.inbounds_meta[$t] = $m' "$STATE_FILE" > "$tmp_st" || {
        rm -f "$tmp_cfg" "$tmp_st"; return 1
    }

    local compiled_cfg
    compiled_cfg=$(mktemp)
    if ! _compile_config_to_file "$tmp_st" "$tmp_cfg" "$compiled_cfg"; then
        rm -f "$tmp_cfg" "$tmp_st" "$compiled_cfg"
        _error "合成节点配置失败。"
        return 1
    fi

    if ! chk_err=$(_preflight_check_config "$compiled_cfg" 2>&1); then
        _error "新增入站节点未通过 sing-box check 校验："
        echo -e "  ${DIM}${chk_err}${NC}" >&2
        rm -f "$tmp_cfg" "$tmp_st" "$compiled_cfg"
        return 1
    fi

    snap_dir=$(_create_backup_snapshot "add_inbound_${tag}") || {
        rm -f "$tmp_cfg" "$tmp_st" "$compiled_cfg"; return 1
    }
    _atomic_write_json "$STATE_FILE" "$tmp_st" && _atomic_write_json "$CONFIG_FILE" "$compiled_cfg"
    local write_rc=$?
    rm -f "$tmp_cfg" "$tmp_st" "$compiled_cfg"
    if [ "$write_rc" -ne 0 ]; then
        _error "保存节点失败。"
        return 1
    fi

    if [ "$DRY_RUN" != "1" ] && [ -x "$SINGBOX_BIN" ]; then
        if ! _service_action restart; then
            _error "重启 sing-box 失败，正在自动回滚..."
            [ -f "$snap_dir/sbn_state.json" ] && cp -pf "$snap_dir/sbn_state.json" "$STATE_FILE"
            [ -f "$snap_dir/config.json" ] && cp -pf "$snap_dir/config.json" "$CONFIG_FILE"
            _service_action restart >/dev/null 2>&1 || true
            return 1
        fi
    fi
    return 0
}

_menu_add_inbound() {
    if [ ! -x "$SINGBOX_BIN" ]; then
        _warn "检测到尚未安装 sing-box 核心。"
        if _confirm "是否现在自动下载并安装官方最新稳定版 sing-box?" "Y"; then
            _install_or_update_singbox_core || return 1
        else
            return 1
        fi
    fi

    echo ""
    echo -e "  ${CYAN}╔═════════════════════════════════════════════╗${NC}"
    echo -e "  ${CYAN}║               添加入站代理节点              ║${NC}"
    echo -e "  ${CYAN}╚═════════════════════════════════════════════╝${NC}"
    echo -e "    ${GREEN}[1]${NC} VLESS + TCP + Reality + Vision  ${DIM}(推荐主力抗封锁)${NC}"
    echo -e "    ${GREEN}[2]${NC} Hysteria2 (UDP/QUIC)            ${DIM}(适合高延迟/弱网加速)${NC}"
    echo -e "    ${GREEN}[3]${NC} TUIC v5 (UDP/QUIC)              ${DIM}(低延迟双栈直连)${NC}"
    echo -e "    ${GREEN}[4]${NC} Shadowsocks / SS2022            ${DIM}(轻量高速 TCP+UDP)${NC}"
    echo -e "    ${GREEN}[5]${NC} AnyTLS                          ${DIM}(sing-box 1.12+ 伪装填充)${NC}"
    echo -e "    ${GREEN}[6]${NC} VLESS + WebSocket (+可选 TLS)   ${DIM}(支持直连或 CDN 回源)${NC}"
    echo -e "    ${GREEN}[7]${NC} Trojan + TLS                    ${DIM}(经典 TLS 节点)${NC}"
    echo -e "    ${GREEN}[8]${NC} SOCKS5                          ${DIM}(带账号密码认证)${NC}"
    echo -e "    ${YELLOW}[0]${NC} 返回上级菜单"
    echo ""
    local p_choice
    read -r -p "  请选择协议 [0-8]: " p_choice
    [ "${p_choice:-0}" = "0" ] && return 0

    local proto_net="tcp"
    case "$p_choice" in
        2|3) proto_net="udp" ;;
        4)   proto_net="tcp+udp" ;;
        1|5|6|7|8) proto_net="tcp" ;;
        *) _error "无效协议编号"; return 1 ;;
    esac

    _prompt_client_address_and_ports "$proto_net" || return 1
    local lport="$SELECTED_LISTEN_PORT" eport="$SELECTED_EXT_PORT" chost="$SELECTED_CLIENT_HOST"
    local tag="" name="" inb_json="" meta_json=""

    case "$p_choice" in
        1)
            local sni uuid kp priv pub sid
            read -r -p "  请输入 Reality 伪装域名 SNI (默认 ${DEFAULT_REALITY_SNI}): " sni
            sni="${sni:-$DEFAULT_REALITY_SNI}"
            read -r -p "  请输入节点备注名称 (默认 VLESS-Reality-${eport}): " name
            name="${name:-VLESS-Reality-${eport}}"
            uuid=$("$SINGBOX_BIN" generate uuid)
            kp=$("$SINGBOX_BIN" generate reality-keypair)
            priv=$(awk '/PrivateKey/ {print $2}' <<< "$kp")
            pub=$(awk '/PublicKey/ {print $2}' <<< "$kp")
            sid=$("$SINGBOX_BIN" generate rand --hex 8)
            tag="vless-in-${lport}"
            inb_json=$(jq -cn --arg t "$tag" --argjson p "$lport" --arg u "$uuid" --arg sn "$sni" --arg pk "$priv" --arg sid "$sid" '{
                type: "vless", tag: $t, listen: "::", listen_port: $p,
                users: [{uuid: $u, flow: "xtls-rprx-vision"}],
                tls: {
                    enabled: true, server_name: $sn,
                    reality: {
                        enabled: true,
                        handshake: {server: $sn, server_port: 443},
                        private_key: $pk,
                        short_id: [$sid]
                    }
                }
            }')
            meta_json=$(jq -cn --arg n "$name" --arg h "$chost" --argjson ep "$eport" --arg pbk "$pub" --arg sid "$sid" \
                '{name:$n, host:$h, ext_port:$ep, public_key:$pbk, short_id:$sid}')
            ;;
        2)
            local sni pw obfs_pw cert_p key_p
            read -r -p "  请输入自签证书 SNI 域名 (默认 www.bing.com): " sni
            sni="${sni:-www.bing.com}"
            read -r -p "  可选 Salamander 混淆密码 (留空不开启混淆): " obfs_pw
            read -r -p "  请输入节点备注名称 (默认 HY2-${eport}): " name
            name="${name:-HY2-${eport}}"
            pw=$("$SINGBOX_BIN" generate rand --hex 16)
            tag="hy2-in-${lport}"
            cert_p="${SINGBOX_DIR}/certs/${tag}.crt"
            key_p="${SINGBOX_DIR}/certs/${tag}.key"
            _generate_self_signed_cert "$sni" "$cert_p" "$key_p" || return 1
            inb_json=$(jq -cn --arg t "$tag" --argjson p "$lport" --arg pw "$pw" --arg sn "$sni" \
                --arg cp "$cert_p" --arg kp "$key_p" --arg opw "$obfs_pw" '
                {
                    type: "hysteria2", tag: $t, listen: "::", listen_port: $p,
                    users: [{password: $pw}],
                    tls: {enabled: true, server_name: $sn, alpn: ["h3"], certificate_path: $cp, key_path: $kp}
                }
                + (if $opw != "" then {obfs: {type: "salamander", password: $opw}} else {} end)
            ')
            meta_json=$(jq -cn --arg n "$name" --arg h "$chost" --argjson ep "$eport" --arg cp "$cert_p" --arg kp "$key_p" \
                '{name:$n, host:$h, ext_port:$ep, cert_path:$cp, key_path:$kp, insecure:true}')
            ;;
        3)
            local sni uuid pw cert_p key_p
            read -r -p "  请输入自签证书 SNI 域名 (默认 www.bing.com): " sni
            sni="${sni:-www.bing.com}"
            read -r -p "  请输入节点备注名称 (默认 TUIC-${eport}): " name
            name="${name:-TUIC-${eport}}"
            uuid=$("$SINGBOX_BIN" generate uuid)
            pw=$("$SINGBOX_BIN" generate rand --hex 12)
            tag="tuic-in-${lport}"
            cert_p="${SINGBOX_DIR}/certs/${tag}.crt"
            key_p="${SINGBOX_DIR}/certs/${tag}.key"
            _generate_self_signed_cert "$sni" "$cert_p" "$key_p" || return 1
            inb_json=$(jq -cn --arg t "$tag" --argjson p "$lport" --arg u "$uuid" --arg pw "$pw" \
                --arg sn "$sni" --arg cp "$cert_p" --arg kp "$key_p" '{
                type: "tuic", tag: $t, listen: "::", listen_port: $p,
                users: [{uuid: $u, password: $pw}],
                congestion_control: "bbr",
                tls: {enabled: true, server_name: $sn, alpn: ["h3"], certificate_path: $cp, key_path: $kp}
            }')
            meta_json=$(jq -cn --arg n "$name" --arg h "$chost" --argjson ep "$eport" --arg cp "$cert_p" --arg kp "$key_p" \
                '{name:$n, host:$h, ext_port:$ep, cert_path:$cp, key_path:$kp, insecure:true}')
            ;;
        4)
            echo -e "  选择 Shadowsocks 加密算法："
            echo -e "    [1] aes-128-gcm (默认)       [4] 2022-blake3-aes-128-gcm"
            echo -e "    [2] aes-256-gcm              [5] 2022-blake3-aes-256-gcm"
            echo -e "    [3] chacha20-ietf-poly1305"
            local mc method="aes-128-gcm" pw=""
            read -r -p "  请选择 [1-5] (默认 1): " mc
            case "${mc:-1}" in
                1) method="aes-128-gcm"; pw=$("$SINGBOX_BIN" generate rand --hex 16) ;;
                2) method="aes-256-gcm"; pw=$("$SINGBOX_BIN" generate rand --hex 16) ;;
                3) method="chacha20-ietf-poly1305"; pw=$("$SINGBOX_BIN" generate rand --hex 16) ;;
                4) method="2022-blake3-aes-128-gcm"; pw=$("$SINGBOX_BIN" generate rand --base64 16 | tr -d '\r\n') ;;
                5) method="2022-blake3-aes-256-gcm"; pw=$("$SINGBOX_BIN" generate rand --base64 32 | tr -d '\r\n') ;;
                *) _error "无效算法编号"; return 1 ;;
            esac
            read -r -p "  请输入节点备注名称 (默认 SS-${eport}): " name
            name="${name:-SS-${eport}}"
            tag="ss-in-${lport}"
            inb_json=$(jq -cn --arg t "$tag" --argjson p "$lport" --arg m "$method" --arg pw "$pw" '{
                type: "shadowsocks", tag: $t, listen: "::", listen_port: $p,
                method: $m, password: $pw
            }')
            meta_json=$(jq -cn --arg n "$name" --arg h "$chost" --argjson ep "$eport" '{name:$n, host:$h, ext_port:$ep}')
            ;;
        5)
            local sni pw cert_p key_p
            read -r -p "  请输入自签证书 SNI 域名 (默认 www.bing.com): " sni
            sni="${sni:-www.bing.com}"
            read -r -p "  请输入节点备注名称 (默认 AnyTLS-${eport}): " name
            name="${name:-AnyTLS-${eport}}"
            pw=$("$SINGBOX_BIN" generate rand --hex 16)
            tag="anytls-in-${lport}"
            cert_p="${SINGBOX_DIR}/certs/${tag}.crt"
            key_p="${SINGBOX_DIR}/certs/${tag}.key"
            _generate_self_signed_cert "$sni" "$cert_p" "$key_p" || return 1
            inb_json=$(jq -cn --arg t "$tag" --argjson p "$lport" --arg pw "$pw" --arg sn "$sni" \
                --arg cp "$cert_p" --arg kp "$key_p" '{
                type: "anytls", tag: $t, listen: "::", listen_port: $p,
                users: [{name: "default", password: $pw}],
                padding_scheme: [],
                tls: {enabled: true, server_name: $sn, certificate_path: $cp, key_path: $kp}
            }')
            meta_json=$(jq -cn --arg n "$name" --arg h "$chost" --argjson ep "$eport" --arg cp "$cert_p" --arg kp "$key_p" \
                '{name:$n, host:$h, ext_port:$ep, cert_path:$cp, key_path:$kp, insecure:true}')
            ;;
        6)
            local ws_path use_tls_ans="Y" sni="" uuid cert_p="" key_p=""
            ws_path="/$("$SINGBOX_BIN" generate rand --hex 4)"
            read -r -p "  请输入 WebSocket 路径 (默认 ${ws_path}): " in_path
            ws_path="${in_path:-$ws_path}"
            [[ "$ws_path" == /* ]] || ws_path="/${ws_path}"
            read -r -p "  是否开启 TLS 自签加密? [Y/n]: " use_tls_ans
            use_tls_ans="${use_tls_ans:-Y}"
            read -r -p "  请输入节点备注名称 (默认 VLESS-WS-${eport}): " name
            name="${name:-VLESS-WS-${eport}}"
            uuid=$("$SINGBOX_BIN" generate uuid)
            tag="vless-ws-in-${lport}"
            if [[ "$use_tls_ans" =~ ^[Yy] ]]; then
                read -r -p "  请输入 SNI 域名 (默认 ${chost}): " sni
                sni="${sni:-$chost}"
                cert_p="${SINGBOX_DIR}/certs/${tag}.crt"
                key_p="${SINGBOX_DIR}/certs/${tag}.key"
                _generate_self_signed_cert "$sni" "$cert_p" "$key_p" || return 1
                inb_json=$(jq -cn --arg t "$tag" --argjson p "$lport" --arg u "$uuid" --arg pa "$ws_path" \
                    --arg sn "$sni" --arg cp "$cert_p" --arg kp "$key_p" '{
                    type: "vless", tag: $t, listen: "::", listen_port: $p,
                    users: [{uuid: $u}],
                    tls: {enabled: true, server_name: $sn, certificate_path: $cp, key_path: $kp},
                    transport: {type: "ws", path: $pa, max_early_data: 2048, early_data_header_name: "Sec-WebSocket-Protocol"}
                }')
                meta_json=$(jq -cn --arg n "$name" --arg h "$chost" --argjson ep "$eport" --arg cp "$cert_p" --arg kp "$key_p" \
                    '{name:$n, host:$h, ext_port:$ep, cert_path:$cp, key_path:$kp, insecure:true}')
            else
                inb_json=$(jq -cn --arg t "$tag" --argjson p "$lport" --arg u "$uuid" --arg pa "$ws_path" '{
                    type: "vless", tag: $t, listen: "::", listen_port: $p,
                    users: [{uuid: $u}],
                    transport: {type: "ws", path: $pa, max_early_data: 2048, early_data_header_name: "Sec-WebSocket-Protocol"}
                }')
                meta_json=$(jq -cn --arg n "$name" --arg h "$chost" --argjson ep "$eport" '{name:$n, host:$h, ext_port:$ep, insecure:false}')
            fi
            ;;
        7)
            local sni pw cert_p key_p
            read -r -p "  请输入自签证书 SNI 域名 (默认 www.bing.com): " sni
            sni="${sni:-www.bing.com}"
            read -r -p "  请输入节点备注名称 (默认 Trojan-${eport}): " name
            name="${name:-Trojan-${eport}}"
            pw=$("$SINGBOX_BIN" generate rand --hex 16)
            tag="trojan-in-${lport}"
            cert_p="${SINGBOX_DIR}/certs/${tag}.crt"
            key_p="${SINGBOX_DIR}/certs/${tag}.key"
            _generate_self_signed_cert "$sni" "$cert_p" "$key_p" || return 1
            inb_json=$(jq -cn --arg t "$tag" --argjson p "$lport" --arg pw "$pw" --arg sn "$sni" \
                --arg cp "$cert_p" --arg kp "$key_p" '{
                type: "trojan", tag: $t, listen: "::", listen_port: $p,
                users: [{password: $pw}],
                tls: {enabled: true, server_name: $sn, certificate_path: $cp, key_path: $kp}
            }')
            meta_json=$(jq -cn --arg n "$name" --arg h "$chost" --argjson ep "$eport" --arg cp "$cert_p" --arg kp "$key_p" \
                '{name:$n, host:$h, ext_port:$ep, cert_path:$cp, key_path:$kp, insecure:true}')
            ;;
        8)
            local s_user s_pass
            s_user="u$("$SINGBOX_BIN" generate rand --hex 3)"
            s_pass=$("$SINGBOX_BIN" generate rand --hex 10)
            read -r -p "  请输入 SOCKS5 用户名 (默认 ${s_user}): " in_u
            s_user="${in_u:-$s_user}"
            read -r -p "  请输入 SOCKS5 密码 (默认 ${s_pass}): " in_p
            s_pass="${in_p:-$s_pass}"
            read -r -p "  请输入节点备注名称 (默认 SOCKS5-${eport}): " name
            name="${name:-SOCKS5-${eport}}"
            tag="socks-in-${lport}"
            inb_json=$(jq -cn --arg t "$tag" --argjson p "$lport" --arg u "$s_user" --arg pw "$s_pass" '{
                type: "socks", tag: $t, listen: "::", listen_port: $p,
                users: [{username: $u, password: $pw}]
            }')
            meta_json=$(jq -cn --arg n "$name" --arg h "$chost" --argjson ep "$eport" '{name:$n, host:$h, ext_port:$ep}')
            ;;
    esac

    if _with_lock _commit_new_inbound "$inb_json" "$meta_json" "$tag"; then
        _success "入站节点 [${name}] 创建并启动成功！"
        _print_single_inbound_share "$tag"
    fi
}

_build_inbound_share_uri() {
    local tag="$1"
    local inb meta
    inb=$(jq -c --arg t "$tag" '.inbounds[]? | select(.tag == $t)' "$CONFIG_FILE" 2>/dev/null)
    [ -n "$inb" ] || return 1
    meta=$(jq -c --arg t "$tag" '.inbounds_meta[$t] // {}' "$STATE_FILE" 2>/dev/null)

    local type lport eport host name enc_name url_host
    type=$(jq -r '.type // ""' <<< "$inb")
    lport=$(jq -r '.listen_port // 0' <<< "$inb")
    eport=$(jq -r --argjson lp "$lport" '.ext_port // $lp' <<< "$meta")
    host=$(jq -r '.host // empty' <<< "$meta")
    if [ -z "$host" ]; then
        _detect_public_ips
        host="${CACHED_IPV6:-${CACHED_IPV4:-YOUR_SERVER_IP}}"
    fi
    name=$(jq -r --arg t "$tag" '.name // $t' <<< "$meta")
    enc_name=$(_url_encode "$name")
    url_host="$host"
    [[ "$host" == *:* && "$host" != \[* ]] && url_host="[${host}]"

    case "$type" in
        vless)
            local uuid flow tls_en reality_en sni tr_type path pbk sid insec
            uuid=$(jq -r '.users[0].uuid // empty' <<< "$inb")
            flow=$(jq -r '.users[0].flow // empty' <<< "$inb")
            tls_en=$(jq -r '.tls.enabled // false' <<< "$inb")
            reality_en=$(jq -r '.tls.reality.enabled // false' <<< "$inb")
            sni=$(jq -r '.tls.server_name // empty' <<< "$inb")
            tr_type=$(jq -r '.transport.type // "tcp"' <<< "$inb")
            path=$(jq -r '.transport.path // "/"' <<< "$inb")
            pbk=$(jq -r '.public_key // empty' <<< "$meta")
            sid=$(jq -r '.short_id // empty' <<< "$meta")
            [ -z "$sid" ] && sid=$(jq -r '.tls.reality.short_id[0] // empty' <<< "$inb")
            insec=$(jq -r 'if .insecure == false then "0" else "1" end' <<< "$meta")

            if [ "$reality_en" = "true" ]; then
                local q="encryption=none&security=reality&sni=${sni}&fp=chrome&pbk=${pbk}&sid=${sid}&type=${tr_type}"
                [ -n "$flow" ] && q="${q}&flow=${flow}"
                [ "$tr_type" = "xhttp" ] && q="${q}&path=$(_url_encode "$path")&mode=stream-one&alpn=h2"
                printf 'vless://%s@%s:%s?%s#%s\n' "$uuid" "$url_host" "$eport" "$q" "$enc_name"
            elif [ "$tls_en" = "true" ]; then
                local q="encryption=none&security=tls&sni=${sni}&fp=chrome&type=${tr_type}&insecure=${insec}"
                [ "$tr_type" = "ws" ] && q="${q}&host=${sni}&path=$(_url_encode "$path")"
                printf 'vless://%s@%s:%s?%s#%s\n' "$uuid" "$url_host" "$eport" "$q" "$enc_name"
            else
                local q="encryption=none&security=none&type=${tr_type}"
                [ "$tr_type" = "ws" ] && q="${q}&path=$(_url_encode "$path")"
                printf 'vless://%s@%s:%s?%s#%s\n' "$uuid" "$url_host" "$eport" "$q" "$enc_name"
            fi
            ;;
        hysteria2)
            local pw sni obfs opw insec q
            pw=$(jq -r '.users[0].password // empty' <<< "$inb")
            sni=$(jq -r '.tls.server_name // empty' <<< "$inb")
            obfs=$(jq -r '.obfs.type // empty' <<< "$inb")
            opw=$(jq -r '.obfs.password // empty' <<< "$inb")
            insec=$(jq -r 'if .insecure == false then "0" else "1" end' <<< "$meta")
            q="sni=${sni}&insecure=${insec}"
            [ "$obfs" = "salamander" ] && [ -n "$opw" ] && q="${q}&obfs=salamander&obfs-password=$(_url_encode "$opw")"
            printf 'hysteria2://%s@%s:%s?%s#%s\n' "$(_url_encode "$pw")" "$url_host" "$eport" "$q" "$enc_name"
            ;;
        tuic)
            local uuid pw sni cc insec
            uuid=$(jq -r '.users[0].uuid // empty' <<< "$inb")
            pw=$(jq -r '.users[0].password // empty' <<< "$inb")
            sni=$(jq -r '.tls.server_name // empty' <<< "$inb")
            cc=$(jq -r '.congestion_control // "bbr"' <<< "$inb")
            insec=$(jq -r 'if .insecure == false then "0" else "1" end' <<< "$meta")
            printf 'tuic://%s:%s@%s:%s?congestion_control=%s&alpn=h3&sni=%s&udp_relay_mode=native&allow_insecure=%s#%s\n' \
                "$uuid" "$(_url_encode "$pw")" "$url_host" "$eport" "$cc" "$sni" "$insec" "$enc_name"
            ;;
        shadowsocks)
            local m pw b64_cred
            m=$(jq -r '.method // empty' <<< "$inb")
            pw=$(jq -r '.password // empty' <<< "$inb")
            if [[ "$m" == 2022-blake3-* ]]; then
                printf 'ss://%s:%s@%s:%s#%s\n' "$m" "$(_url_encode "$pw")" "$url_host" "$eport" "$enc_name"
            else
                b64_cred=$(_b64_encode_nopad "${m}:${pw}")
                printf 'ss://%s@%s:%s#%s\n' "$b64_cred" "$url_host" "$eport" "$enc_name"
            fi
            ;;
        anytls)
            local pw sni insec
            pw=$(jq -r '.users[0].password // empty' <<< "$inb")
            sni=$(jq -r '.tls.server_name // empty' <<< "$inb")
            insec=$(jq -r 'if .insecure == false then "0" else "1" end' <<< "$meta")
            printf 'anytls://%s@%s:%s?sni=%s&insecure=%s#%s\n' "$(_url_encode "$pw")" "$url_host" "$eport" "$sni" "$insec" "$enc_name"
            ;;
        trojan)
            local pw sni insec tr_type path q
            pw=$(jq -r '.users[0].password // empty' <<< "$inb")
            sni=$(jq -r '.tls.server_name // empty' <<< "$inb")
            tr_type=$(jq -r '.transport.type // "tcp"' <<< "$inb")
            path=$(jq -r '.transport.path // "/"' <<< "$inb")
            insec=$(jq -r 'if .insecure == false then "0" else "1" end' <<< "$meta")
            q="security=tls&sni=${sni}&type=${tr_type}&insecure=${insec}"
            [ "$tr_type" = "ws" ] && q="${q}&host=${sni}&path=$(_url_encode "$path")"
            printf 'trojan://%s@%s:%s?%s#%s\n' "$(_url_encode "$pw")" "$url_host" "$eport" "$q" "$enc_name"
            ;;
        socks)
            local u pw
            u=$(jq -r '.users[0].username // empty' <<< "$inb")
            pw=$(jq -r '.users[0].password // empty' <<< "$inb")
            if [ -n "$u" ] || [ -n "$pw" ]; then
                printf 'socks5://%s:%s@%s:%s#%s\n' "$(_url_encode "$u")" "$(_url_encode "$pw")" "$url_host" "$eport" "$enc_name"
            else
                printf 'socks5://%s:%s#%s\n' "$url_host" "$eport" "$enc_name"
            fi
            ;;
        *)
            printf '# [%s] 暂不支持自动拼装单行 URI，请查看 config.json (tag=%s, port=%s)\n' "$type" "$tag" "$lport"
            ;;
    esac
}

_print_single_inbound_share() {
    local tag="$1" uri
    uri=$(_build_inbound_share_uri "$tag") || return 1
    echo ""
    echo -e "  ${CYAN}─────────────────── 节点分享链接 ───────────────────${NC}"
    echo -e "  ${GREEN}${uri}${NC}"
    echo -e "  ${CYAN}────────────────────────────────────────────────────${NC}"
}

_menu_view_inbounds() {
    _sync_existing_inbounds_meta
    local count
    count=$(jq '.inbounds | length' "$CONFIG_FILE" 2>/dev/null || echo 0)
    echo ""
    if [ "$count" -eq 0 ]; then
        _warn "当前没有任何入站节点，请先在主菜单 [1] 添加节点。"
        return 0
    fi

    echo -e "  ${CYAN}╔═════════════════════════════════════════════════════════════╗${NC}"
    echo -e "  ${CYAN}║                  本机入站节点列表与分享链接                 ║${NC}"
    echo -e "  ${CYAN}╚═════════════════════════════════════════════════════════════╝${NC}"

    local idx=1 tag type lport name host eport uri
    while IFS=$'\t' read -r tag type lport; do
        [ -n "$tag" ] || continue
        name=$(jq -r --arg t "$tag" '.inbounds_meta[$t].name // $t' "$STATE_FILE")
        host=$(jq -r --arg t "$tag" '.inbounds_meta[$t].host // "未绑定(自动探测)"' "$STATE_FILE")
        eport=$(jq -r --arg t "$tag" --argjson lp "$lport" '.inbounds_meta[$t].ext_port // $lp' "$STATE_FILE")
        uri=$(_build_inbound_share_uri "$tag")
        echo ""
        echo -e "  ${GREEN}[#${idx}]${NC} ${BOLD}${name}${NC}  ${DIM}(tag: ${tag} | 协议: ${type} | 本机监听: ${lport} -> 外部端口: ${eport} | 地址: ${host})${NC}"
        echo -e "  ${uri}"
        idx=$((idx + 1))
    done < <(jq -r '.inbounds[]? | "\(.tag)\t\(.type)\t\(.listen_port // 0)"' "$CONFIG_FILE")

    echo ""
    echo -e "  ${DIM}提示：若存量节点的连接地址(如 IPv6)或 NAT 外部端口需要调整，可在主菜单 [3] 一键修改。${NC}"
}

_menu_modify_or_delete_inbound() {
    _sync_existing_inbounds_meta
    local tags=() idx=1 t tp lp nm h ep
    echo ""
    while IFS=$'\t' read -r t tp lp; do
        [ -n "$t" ] || continue
        tags+=("$t")
        nm=$(jq -r --arg t "$t" '.inbounds_meta[$t].name // $t' "$STATE_FILE")
        h=$(jq -r --arg t "$t" '.inbounds_meta[$t].host // "自动"' "$STATE_FILE")
        ep=$(jq -r --arg t "$t" --argjson lp "$lp" '.inbounds_meta[$t].ext_port // $lp' "$STATE_FILE")
        echo -e "    ${GREEN}[${idx}]${NC} ${nm}  (${tp} | 监听:${lp} / 外部:${ep} | 地址:${h})"
        idx=$((idx + 1))
    done < <(jq -r '.inbounds[]? | "\(.tag)\t\(.type)\t\(.listen_port // 0)"' "$CONFIG_FILE")

    if [ "${#tags[@]}" -eq 0 ]; then
        _warn "当前没有入站节点可操作。"
        return 0
    fi

    echo -e "    ${YELLOW}[0]${NC} 返回主菜单"
    echo ""
    local sel
    read -r -p "  请选择节点编号 [0-${#tags[@]}]: " sel
    [[ "${sel:-0}" == "0" ]] && return 0
    if [[ ! "$sel" =~ ^[0-9]+$ ]] || (( sel < 1 || sel > ${#tags[@]} )); then
        _error "编号无效。"
        return 1
    fi

    local target_tag="${tags[$((sel - 1))]}"
    echo ""
    echo -e "  已选节点 [${target_tag}]："
    echo -e "    ${GREEN}[1]${NC} 修改客户端连接地址 (IPv4 / IPv6 / 域名) 与 NAT 外部映射端口"
    echo -e "    ${GREEN}[2]${NC} 修改本机实际监听端口"
    echo -e "    ${GREEN}[3]${NC} 修改节点备注名称"
    echo -e "    ${RED}[4]${NC} 删除该入站节点"
    echo -e "    ${YELLOW}[0]${NC} 取消"
    local act
    read -r -p "  请选择操作 [0-4]: " act
    case "$act" in
        1)
            _detect_public_ips
            local cur_h cur_ep new_h new_ep
            cur_h=$(jq -r --arg t "$target_tag" '.inbounds_meta[$t].host // ""' "$STATE_FILE")
            cur_ep=$(jq -r --arg t "$target_tag" '.inbounds_meta[$t].ext_port // 0' "$STATE_FILE")
            [ -n "$CACHED_IPV4" ] && echo -e "  ${DIM}参考本机 IPv4: ${CACHED_IPV4}${NC}"
            [ -n "$CACHED_IPV6" ] && echo -e "  ${DIM}参考本机 IPv6: ${CACHED_IPV6}${NC}"
            read -r -p "  请输入新客户端连接地址 (回车保持 [${cur_h}]): " new_h
            new_h="${new_h:-$cur_h}"; new_h="${new_h#[}"; new_h="${new_h%]}"
            _is_valid_host "$new_h" || { _error "地址格式无效"; return 1; }
            read -r -p "  请输入 NAT 外部连接端口 (回车保持 [${cur_ep}]): " new_ep
            new_ep="${new_ep:-$cur_ep}"
            _is_valid_port "$new_ep" || { _error "端口无效"; return 1; }

            local tmp_st
            tmp_st=$(mktemp)
            jq --arg t "$target_tag" --arg h "$new_h" --argjson ep "$new_ep" \
                '.inbounds_meta[$t].host = $h | .inbounds_meta[$t].ext_port = $ep' "$STATE_FILE" > "$tmp_st"
            _with_lock _atomic_write_json "$STATE_FILE" "$tmp_st"
            rm -f "$tmp_st"
            _success "连接地址与外部端口已更新！"
            _print_single_inbound_share "$target_tag"
            ;;
        2)
            local new_lp
            read -r -p "  请输入新的本机监听端口 [1-65535]: " new_lp
            _is_valid_port "$new_lp" || { _error "端口无效"; return 1; }
            _is_port_in_use "$new_lp" "tcp+udp" "$target_tag" && return 1
            local tmp_cfg tmp_st snap
            tmp_cfg=$(mktemp); tmp_st=$(mktemp)
            jq --arg t "$target_tag" --argjson p "$new_lp" \
                '(.inbounds[] | select(.tag == $t) | .listen_port) = $p' "$CONFIG_FILE" > "$tmp_cfg"
            jq --arg t "$target_tag" --argjson p "$new_lp" \
                '.inbounds_meta[$t].ext_port = $p' "$STATE_FILE" > "$tmp_st"
            if _preflight_check_config "$tmp_cfg" >/dev/null 2>&1; then
                snap=$(_create_backup_snapshot "mod_port_${target_tag}")
                _with_lock _atomic_write_json "$CONFIG_FILE" "$tmp_cfg"
                _with_lock _atomic_write_json "$STATE_FILE" "$tmp_st"
                _service_action restart && _success "监听端口已改为 ${new_lp} 并重启生效！" || {
                    _error "重启失败，回滚中..."
                    [ -f "$snap/config.json" ] && cp -pf "$snap/config.json" "$CONFIG_FILE"
                    [ -f "$snap/sbn_state.json" ] && cp -pf "$snap/sbn_state.json" "$STATE_FILE"
                    _service_action restart >/dev/null 2>&1 || true
                }
            else
                _error "新端口配置校验未通过。"
            fi
            rm -f "$tmp_cfg" "$tmp_st"
            ;;
        3)
            local new_nm tmp_st
            read -r -p "  请输入新节点名称: " new_nm
            [ -n "$new_nm" ] || { _error "名称不能为空"; return 1; }
            tmp_st=$(mktemp)
            jq --arg t "$target_tag" --arg n "$new_nm" '.inbounds_meta[$t].name = $n' "$STATE_FILE" > "$tmp_st"
            _with_lock _atomic_write_json "$STATE_FILE" "$tmp_st"
            rm -f "$tmp_st"
            _success "节点备注名已更新为 [${new_nm}]。"
            ;;
        4)
            _confirm "确认删除入站节点 [${target_tag}]?" "N" || return 0
            local tmp_cfg tmp_st snap
            tmp_cfg=$(mktemp); tmp_st=$(mktemp)
            jq --arg t "$target_tag" '.inbounds = ((.inbounds // []) | map(select(.tag != $t)))' "$CONFIG_FILE" > "$tmp_cfg"
            jq --arg t "$target_tag" 'del(.inbounds_meta[$t])' "$STATE_FILE" > "$tmp_st"
            snap=$(_create_backup_snapshot "del_inbound_${target_tag}")
            _with_lock _atomic_write_json "$CONFIG_FILE" "$tmp_cfg"
            _with_lock _atomic_write_json "$STATE_FILE" "$tmp_st"
            rm -f "$tmp_cfg" "$tmp_st"
            [ "$DRY_RUN" != "1" ] && _is_service_running && _service_action restart >/dev/null 2>&1 || true
            _success "已删除入站节点 [${target_tag}]。"
            ;;
    esac
}

# --- 分流出口管理 (导入多协议落地节点 / 列表 / 连通测试 / 删除保护) ---
_generate_unique_outbound_tag() {
    local base="out" n=1 candidate
    while true; do
        candidate="${base}-${n}"
        if ! jq -e --arg t "$candidate" '.outbounds[]? | select(.tag == $t)' "$STATE_FILE" >/dev/null 2>&1; then
            printf '%s' "$candidate"
            return 0
        fi
        n=$((n + 1))
    done
}

_outbound_display_label() {
    local tag="$1"
    case "$tag" in
        direct)   printf 'direct (本机直出)' ;;
        reject|block) printf 'reject (阻断拦截)' ;;
        warp-out)
            if [ "$(jq -r '.warp.enabled // false' "$STATE_FILE" 2>/dev/null)" = "true" ]; then
                printf 'warp-out (Cloudflare WARP)'
            else
                printf 'warp-out (WARP 未启用)'
            fi
            ;;
        *)
            local info
            info=$(jq -r --arg t "$tag" '.outbounds[]? | select(.tag == $t) | "\(.name) [\(.protocol)]"' "$STATE_FILE" 2>/dev/null)
            if [ -n "$info" ]; then
                printf '%s (%s)' "$info" "$tag"
            else
                printf '%s (未知出口)' "$tag"
            fi
            ;;
    esac
}

_import_outbound_uri_noninteractive() {
    local uri="$1" custom_name="${2:-}"
    _init_state_and_config
    local new_tag
    new_tag=$(_generate_unique_outbound_tag)
    _parse_any_outbound_uri "$uri" "$new_tag" || return 1
    local final_name="${custom_name:-$PARSED_OUTBOUND_NAME}"

    local tmp_st
    tmp_st=$(mktemp)
    jq --arg t "$new_tag" --arg n "$final_name" --arg p "$PARSED_OUTBOUND_PROTO" \
       --arg h "$PARSED_OUTBOUND_HOST" --argjson prt "${PARSED_OUTBOUND_PORT:-0}" \
       --argjson cfg "$PARSED_OUTBOUND_JSON" '
        .outbounds = ((.outbounds // []) + [{
            tag: $t,
            name: $n,
            protocol: $p,
            server: $h,
            server_port: $prt,
            config: $cfg
        }])
    ' "$STATE_FILE" > "$tmp_st"

    if _with_lock _apply_state_transaction "$tmp_st" "add_outbound_${new_tag}"; then
        rm -f "$tmp_st"
        _success "成功导入分流出口: [${final_name}] (标签: ${new_tag}, 协议: ${PARSED_OUTBOUND_PROTO}, 目标: $(_mask_addr "$PARSED_OUTBOUND_HOST"):${PARSED_OUTBOUND_PORT})"
        LAST_IMPORTED_OUTBOUND_TAG="$new_tag"
        return 0
    fi
    rm -f "$tmp_st"
    return 1
}

_print_outbounds_table() {
    local show_plain="${1:-0}"
    echo -e "  ${CYAN}当前可用分流出口池：${NC}"
    echo -e "    ${DIM}● 系统内置:${NC} ${GREEN}direct${NC} (本机直出)  |  ${RED}reject${NC} (阻断流量)"
    local warp_en warp_ep
    warp_en=$(jq -r '.warp.enabled // false' "$STATE_FILE")
    warp_ep=$(jq -r '"\(.warp.endpoint_host // "engage.cloudflareclient.com"):\(.warp.endpoint_port // 2408)"' "$STATE_FILE")
    if [ "$warp_en" = "true" ]; then
        echo -e "    ${DIM}● WARP出口:${NC} ${GREEN}warp-out${NC} [● 已启用] (WireGuard -> ${warp_ep})"
    else
        echo -e "    ${DIM}● WARP出口:${NC} ${YELLOW}warp-out${NC} [○ 未启用] (可在主菜单 [6] 一键开启)"
    fi

    local cnt
    cnt=$(jq '.outbounds | length' "$STATE_FILE" 2>/dev/null || echo 0)
    if [ "$cnt" -eq 0 ]; then
        echo -e "    ${YELLOW}（暂未导入第三方落地节点，请按 [1] 粘贴分享链接导入）${NC}"
        return 0
    fi

    echo ""
    echo -e "    ${BOLD}序号  出口名称                标签      协议          服务器地址               引用规则数${NC}"
    echo -e "    ──────────────────────────────────────────────────────────────────────────────────────"
    local idx=1 tag name proto srv prt ref_cnt disp_srv
    while IFS=$'\t' read -r tag name proto srv prt; do
        [ -n "$tag" ] || continue
        ref_cnt=$(jq --arg t "$tag" '[.routing.rules[]? | select(.outbound == $t)] | length' "$STATE_FILE")
        if [ "$show_plain" = "1" ]; then
            disp_srv="${srv}:${prt}"
        else
            disp_srv="$(_mask_addr "$srv"):${prt}"
        fi
        printf "    ${GREEN}[%-2d]${NC}  %-22s  %-8s  %-12s  %-23s  %s 条\n" \
            "$idx" "$name" "$tag" "$proto" "$disp_srv" "$ref_cnt"
        idx=$((idx + 1))
    done < <(jq -r '.outbounds[]? | "\(.tag)\t\(.name)\t\(.protocol)\t\(.server)\t\(.server_port)"' "$STATE_FILE")
}

_menu_outbounds() {
    local show_plain=0
    while true; do
        clear
        echo -e "  ${CYAN}╔═════════════════════════════════════════════════════════════╗${NC}"
        echo -e "  ${CYAN}║            分流出口管理 (多协议落地节点导入与选择)          ║${NC}"
        echo -e "  ${CYAN}╚═════════════════════════════════════════════════════════════╝${NC}"
        echo ""
        _print_outbounds_table "$show_plain"
        echo ""
        echo -e "  ─────────────────────────────────────────────────────────────"
        echo -e "    ${GREEN}[1]${NC} 导入分流出口节点 ${DIM}(支持 ss/vless/trojan/vmess/hy2/tuic/anytls/socks5/http/JSON)${NC}"
        echo -e "    ${GREEN}[2]${NC} 批量导入多条出口节点链接"
        echo -e "    ${GREEN}[3]${NC} 测试出口连通性与落地 IP / 地区"
        echo -e "    ${GREEN}[4]${NC} 重命名出口 / 替换节点链接"
        echo -e "    ${GREEN}[5]${NC} 删除分流出口"
        echo -e "    ${GREEN}[6]${NC} 切换服务器地址 脱敏/明文 显示"
        echo -e "    ${YELLOW}[0]${NC} 返回主菜单"
        echo ""
        local ch
        read -r -p "  请选择操作 [0-6]: " ch
        case "${ch:-0}" in
            0) return 0 ;;
            1)
                echo ""
                echo -e "  ${CYAN}请粘贴落地节点的分享链接（如 ss:// vless:// hy2:// trojan:// vmess:// socks5:// 等）：${NC}"
                local link cname
                read -r -p "  链接: " link
                [ -z "$link" ] && continue
                local preview_tag
                preview_tag=$(_generate_unique_outbound_tag)
                if ! _parse_any_outbound_uri "$link" "$preview_tag"; then
                    _pause; continue
                fi
                read -r -p "  请设置该出口的显示名称 (回车默认 [${PARSED_OUTBOUND_NAME}]): " cname
                cname="${cname:-$PARSED_OUTBOUND_NAME}"
                if _import_outbound_uri_noninteractive "$link" "$cname"; then
                    if [ -x "$SINGBOX_BIN" ] && _confirm "是否立即实测该出口 [${cname}] 的连通性与落地地区?" "Y"; then
                        _test_outbound_connectivity "$LAST_IMPORTED_OUTBOUND_TAG" || true
                    fi
                fi
                _pause
                ;;
            2)
                echo ""
                echo -e "  ${CYAN}请逐行粘贴多条分享链接，输入空行结束：${NC}"
                local line ok_n=0 fail_n=0
                while IFS= read -r line; do
                    line="${line%$'\r'}"
                    [ -z "$line" ] && break
                    if _import_outbound_uri_noninteractive "$line" ""; then
                        ok_n=$((ok_n + 1))
                    else
                        fail_n=$((fail_n + 1))
                    fi
                done
                _info "批量导入完成：成功 ${ok_n} 个，失败 ${fail_n} 个。"
                _pause
                ;;
            3)
                echo ""
                local target_t
                target_t=$(_prompt_select_outbound_target "请选择要测试连通性的出口" "0") || continue
                _test_outbound_connectivity "$target_t" || true
                _pause
                ;;
            4)
                local cnt sel
                cnt=$(jq '.outbounds | length' "$STATE_FILE")
                [ "$cnt" -eq 0 ] && { _warn "暂无已导入出口。"; _pause; continue; }
                read -r -p "  请输入要修改的出口序号 [1-${cnt}]: " sel
                if [[ ! "$sel" =~ ^[0-9]+$ ]] || (( sel < 1 || sel > cnt )); then
                    _error "序号无效"; _pause; continue
                fi
                local otag oname
                otag=$(jq -r --argjson i "$((sel - 1))" '.outbounds[$i].tag' "$STATE_FILE")
                oname=$(jq -r --argjson i "$((sel - 1))" '.outbounds[$i].name' "$STATE_FILE")
                echo -e "    [1] 仅修改名称 (当前: ${oname})    [2] 粘贴新链接替换该出口配置"
                local sub_c
                read -r -p "  请选择 [1-2]: " sub_c
                if [ "$sub_c" = "1" ]; then
                    local nn tmp_st
                    read -r -p "  请输入新名称: " nn
                    [ -z "$nn" ] && continue
                    tmp_st=$(mktemp)
                    jq --arg t "$otag" --arg n "$nn" '(.outbounds[] | select(.tag == $t) | .name) = $n' "$STATE_FILE" > "$tmp_st"
                    _with_lock _atomic_write_json "$STATE_FILE" "$tmp_st"
                    rm -f "$tmp_st"
                    _success "已重命名为 [${nn}]。"
                elif [ "$sub_c" = "2" ]; then
                    local nlink tmp_st
                    read -r -p "  请粘贴新的分享链接: " nlink
                    if _parse_any_outbound_uri "$nlink" "$otag"; then
                        tmp_st=$(mktemp)
                        jq --arg t "$otag" --arg p "$PARSED_OUTBOUND_PROTO" --arg h "$PARSED_OUTBOUND_HOST" \
                           --argjson prt "${PARSED_OUTBOUND_PORT:-0}" --argjson cfg "$PARSED_OUTBOUND_JSON" '
                            (.outbounds[] | select(.tag == $t)) |= (. + {
                                protocol: $p, server: $h, server_port: $prt, config: $cfg
                            })
                        ' "$STATE_FILE" > "$tmp_st"
                        _with_lock _apply_state_transaction "$tmp_st" "replace_outbound_${otag}" && _success "出口 [${oname}] 配置已更新并生效！"
                        rm -f "$tmp_st"
                    fi
                fi
                _pause
                ;;
            5)
                local cnt sel
                cnt=$(jq '.outbounds | length' "$STATE_FILE")
                [ "$cnt" -eq 0 ] && { _warn "暂无已导入出口。"; _pause; continue; }
                read -r -p "  请输入要删除的出口序号 [1-${cnt}]: " sel
                if [[ ! "$sel" =~ ^[0-9]+$ ]] || (( sel < 1 || sel > cnt )); then
                    _error "序号无效"; _pause; continue
                fi
                local otag oname ref_n final_t
                otag=$(jq -r --argjson i "$((sel - 1))" '.outbounds[$i].tag' "$STATE_FILE")
                oname=$(jq -r --argjson i "$((sel - 1))" '.outbounds[$i].name' "$STATE_FILE")
                ref_n=$(jq --arg t "$otag" '[.routing.rules[]? | select(.outbound == $t)] | length' "$STATE_FILE")
                final_t=$(jq -r '.routing.final // "direct"' "$STATE_FILE")
                if [ "$ref_n" -gt 0 ] || [ "$final_t" = "$otag" ]; then
                    _warn "出口 [${oname}] 当前正被 ${ref_n} 条分流规则引用（默认兜底: ${final_t}）。"
                    _confirm "删除后将自动把引用该出口的规则回退至 [direct 本机直出]，确认继续?" "N" || continue
                else
                    _confirm "确认删除出口 [${oname}]?" "N" || continue
                fi
                local tmp_st
                tmp_st=$(mktemp)
                jq --arg t "$otag" '
                    .outbounds = ((.outbounds // []) | map(select(.tag != $t)))
                    | .routing.rules = ([(.routing.rules // [])[] | if .outbound == $t then .outbound = "direct" else . end])
                    | if .routing.final == $t then .routing.final = "direct" else . end
                ' "$STATE_FILE" > "$tmp_st"
                _with_lock _apply_state_transaction "$tmp_st" "del_outbound_${otag}" && _success "已删除出口 [${oname}]。"
                rm -f "$tmp_st"
                _pause
                ;;
            6)
                if [ "$show_plain" = "0" ]; then show_plain=1; else show_plain=0; fi
                ;;
        esac
    done
}

# --- 通用出口选择器（列出所有已导入出口 + WARP + direct + reject，供分流规则自由绑定） ---
_prompt_select_outbound_target() {
    local title="${1:-请选择该规则要走的分流出口}" allow_reject="${2:-1}"
    local opts_tags=() opts_desc=()

    # 1. 优先列出所有用户已导入的落地出口
    local t n p s prt
    while IFS=$'\t' read -r t n p s prt; do
        [ -n "$t" ] || continue
        opts_tags+=("$t")
        opts_desc+=("${n}  [${p} | $(_mask_addr "$s"):${prt}]")
    done < <(jq -r '.outbounds[]? | "\(.tag)\t\(.name)\t\(.protocol)\t\(.server)\t\(.server_port)"' "$STATE_FILE")

    # 2. 若 WARP 已启用，列入可选出口
    if [ "$(jq -r '.warp.enabled // false' "$STATE_FILE")" = "true" ]; then
        opts_tags+=("warp-out")
        opts_desc+=("Cloudflare WARP  [WireGuard 出口]")
    fi

    # 3. 系统内置 direct 与 reject
    opts_tags+=("direct")
    opts_desc+=("direct  [本机直出]")
    if [ "$allow_reject" = "1" ]; then
        opts_tags+=("reject")
        opts_desc+=("reject  [阻断/拦截该流量]")
    fi

    echo "" >&2
    echo -e "  ${CYAN}${title}：${NC}" >&2
    local i
    for ((i = 0; i < ${#opts_tags[@]}; i++)); do
        echo -e "    ${GREEN}[$((i + 1))]${NC} ${opts_desc[$i]}" >&2
    done
    local pick
    read -r -p "  请输入出口编号 [1-${#opts_tags[@]}] (默认 1): " pick
    pick="${pick:-1}"
    if [[ ! "$pick" =~ ^[0-9]+$ ]] || (( pick < 1 || pick > ${#opts_tags[@]} )); then
        _error "出口编号无效。"
        return 1
    fi
    printf '%s' "${opts_tags[$((pick - 1))]}"
    return 0
}

# --- 多条分流规则管理引擎 (有序匹配: 1.以下域名走X节点、2.以下域名走Y节点... + 预设 + 文件导入) ---
_summarize_rule_match() {
    local rule_json="$1"
    local preset d_cnt fd_cnt kw_cnt ip_cnt rs_list ex_cnt
    preset=$(jq -r '.preset // ""' <<< "$rule_json")
    d_cnt=$(jq '(.domains // []) | length' <<< "$rule_json")
    fd_cnt=$(jq '(.full_domains // []) | length' <<< "$rule_json")
    kw_cnt=$(jq '(.domain_keywords // []) | length' <<< "$rule_json")
    ip_cnt=$(jq '(.ip_cidrs // []) | length' <<< "$rule_json")
    rs_list=$(jq -r '(.rule_sets // []) | join(",")' <<< "$rule_json")
    ex_cnt=$(jq '((.exclude_domains // []) | length) + ((.exclude_rule_sets // []) | length)' <<< "$rule_json")

    local parts=()
    case "$preset" in
        google-no-youtube) parts+=("预设:Google全系[排除YouTube]") ;;
        ai-builtin)        parts+=("内置AI域名:${d_cnt}条") ;;
        youtube)           parts+=("预设:YouTube媒体") ;;
        google-all)        parts+=("预设:Google全系") ;;
        *)
            [ -n "$rs_list" ] && parts+=("规则集:${rs_list}")
            (( d_cnt + fd_cnt > 0 )) && parts+=("域名:$((d_cnt + fd_cnt))条")
            (( kw_cnt > 0 )) && parts+=("关键字:${kw_cnt}个")
            (( ip_cnt > 0 )) && parts+=("IP段:${ip_cnt}个")
            (( ex_cnt > 0 )) && parts+=("排除:${ex_cnt}项")
            ;;
    esac
    local IFS=' + '
    printf '%s' "${parts[*]:-空规则}"
}

_print_routing_rules_table() {
    local rules_len final_tag
    rules_len=$(jq '.routing.rules | length' "$STATE_FILE" 2>/dev/null || echo 0)
    final_tag=$(jq -r '.routing.final // "direct"' "$STATE_FILE" 2>/dev/null || echo "direct")

    echo -e "  ${CYAN}当前流量分流策略（按序号 #1 -> #N 从上到下依次匹配，命中即走对应出口）：${NC}"
    echo -e "  ─────────────────────────────────────────────────────────────────────────────"
    if [ "$rules_len" -eq 0 ]; then
        echo -e "    ${YELLOW}（当前暂无自定义分流规则，所有流量均走下方默认兜底出口）${NC}"
    else
        local i rjson rname ren rtarget summary state_badge target_disp
        for ((i = 0; i < rules_len; i++)); do
            rjson=$(jq -c --argjson idx "$i" '.routing.rules[$idx]' "$STATE_FILE")
            rname=$(jq -r '.name // "未命名规则"' <<< "$rjson")
            ren=$(jq -r 'if (.enabled // true) then "1" else "0" end' <<< "$rjson")
            rtarget=$(jq -r '.outbound // "direct"' <<< "$rjson")
            summary=$(_summarize_rule_match "$rjson")
            target_disp=$(_outbound_display_label "$rtarget")
            if [ "$ren" = "1" ]; then
                state_badge="${GREEN}● 启用${NC}"
            else
                state_badge="${YELLOW}○ 暂停${NC}"
            fi
            printf "    ${BOLD}#%-2d${NC} [%b] %-22s ${DIM}(%s)${NC}\n" "$((i + 1))" "$state_badge" "$rname" "$summary"
            echo -e "         └──► 走出口: ${CYAN}${target_disp}${NC}"
        done
    fi
    echo -e "  ─────────────────────────────────────────────────────────────────────────────"
    echo -e "    ${BOLD}#* ${NC} [${GREEN}● 兜底${NC}] 其他未命中上述规则的所有流量  ──►  ${GREEN}$(_outbound_display_label "$final_tag")${NC}"
}

_apply_quick_google_ai_preset() {
    local target_tag="$1"
    _init_state_and_config
    local ai_file tmp_st
    ai_file=$(mktemp)
    _builtin_ai_domains | jq -R 'select(length > 0)' | jq -sc 'unique' > "$ai_file"

    tmp_st=$(mktemp)
    jq --slurpfile ai "$ai_file" --arg out "$target_tag" '
        ($ai[0]) as $ai_domains
        | .routing.rules = (
            [
                {
                    id: ("rule-google-" + (now | floor | tostring)),
                    name: "Google 服务 (不含 YouTube)",
                    enabled: true,
                    preset: "google-no-youtube",
                    domains: [],
                    full_domains: [],
                    domain_keywords: [],
                    ip_cidrs: [],
                    rule_sets: ["geosite-google"],
                    exclude_rule_sets: ["geosite-youtube"],
                    exclude_domains: [],
                    outbound: $out
                },
                {
                    id: ("rule-ai-" + ((now | floor) + 1 | tostring)),
                    name: "AI 服务分流名单 (250域名)",
                    enabled: true,
                    preset: "ai-builtin",
                    domains: $ai_domains,
                    full_domains: [],
                    domain_keywords: [],
                    ip_cidrs: [],
                    rule_sets: [],
                    exclude_rule_sets: [],
                    exclude_domains: [],
                    outbound: $out
                }
            ]
            + [(.routing.rules // [])[] | select((.preset // "") != "google-no-youtube" and (.preset // "") != "ai-builtin")]
          )
        | .routing.final = "direct"
    ' "$STATE_FILE" > "$tmp_st"
    rm -f "$ai_file"

    if _with_lock _apply_state_transaction "$tmp_st" "preset_google_ai"; then
        rm -f "$tmp_st"
        _success "已配置完成：#1 Google(排除YouTube) -> [${target_tag}]，#2 AI(250域名) -> [${target_tag}]，其余流量(含 YouTube) -> [direct 本机直出]！"
        return 0
    fi
    rm -f "$tmp_st"
    return 1
}

_add_rule_interactive() {
    echo ""
    echo -e "  ${CYAN}─── 新增分流规则（指定某些域名/服务走指定分流出口） ───${NC}"
    echo -e "  请选择该条规则的流量/域名匹配来源："
    echo -e "    ${GREEN}[1]${NC} 手动输入或粘贴域名列表 ${DIM}(支持多行粘贴/空格/逗号分隔，支持 keyword: 与 IP/CIDR)${NC}"
    echo -e "    ${GREEN}[2]${NC} 从服务器本地 .txt 文件导入域名列表 ${DIM}(一行一个域名)${NC}"
    echo -e "    ${GREEN}[3]${NC} 从远程 URL 拉取 .txt 域名列表"
    echo -e "    ${GREEN}[4]${NC} 选择内置常用分流预设 ${DIM}(Google排除YouTube / 内置250条AI域名 / 流媒体 / Telegram 等)${NC}"
    echo -e "    ${YELLOW}[0]${NC} 取消"
    local src_mode
    read -r -p "  请选择 [0-4]: " src_mode
    [ "${src_mode:-0}" = "0" ] && return 0

    local r_name="" r_preset="" parsed_file
    parsed_file=$(mktemp)
    echo '{"domains":[],"full_domains":[],"domain_keywords":[],"ip_cidrs":[],"rule_sets":[],"exclude_rule_sets":[],"exclude_domains":[]}' > "$parsed_file"

    case "$src_mode" in
        1)
            echo ""
            echo -e "  ${CYAN}请输入或粘贴域名列表（支持多行粘贴，输入空行结束；示例: openai.com, claude.ai 或 keyword:google）：${NC}"
            local raw_buf="" line
            while IFS= read -r line; do
                line="${line%$'\r'}"
                [ -z "$line" ] && break
                raw_buf+="${line}"$'\n'
            done
            local pjson
            pjson=$(printf '%s' "$raw_buf" | _parse_domain_lines_to_json)
            local total_n
            total_n=$(jq '(.domains|length)+(.full_domains|length)+(.domain_keywords|length)+(.ip_cidrs|length)' <<< "$pjson")
            if [ "$total_n" -eq 0 ]; then
                _error "未解析到任何有效域名、关键词或 IP 段。"
                rm -f "$parsed_file"; return 1
            fi
            jq --argjson p "$pjson" '. * $p' "$parsed_file" > "${parsed_file}.2" && mv -f "${parsed_file}.2" "$parsed_file"
            _info "已识别 ${total_n} 条匹配项。"
            read -r -p "  请为这条分流规则命名 (如 AI分流 / 流媒体): " r_name
            r_name="${r_name:-自定义分流(${total_n}条)}"
            ;;
        2)
            local fpath
            read -r -p "  请输入服务器上的域名文件路径 (如 /root/ai.txt): " fpath
            [ -f "$fpath" ] || { _error "文件不存在: ${fpath}"; rm -f "$parsed_file"; return 1; }
            local pjson_f
            pjson_f=$(mktemp)
            _parse_domain_lines_to_json < "$fpath" > "$pjson_f"
            local total_n
            total_n=$(jq '(.domains|length)+(.full_domains|length)+(.domain_keywords|length)+(.ip_cidrs|length)' "$pjson_f")
            if [ "$total_n" -eq 0 ]; then
                _error "文件中未解析到有效域名。"
                rm -f "$parsed_file" "$pjson_f"; return 1
            fi
            jq --slurpfile p "$pjson_f" '. * $p[0]' "$parsed_file" > "${parsed_file}.2" && mv -f "${parsed_file}.2" "$parsed_file"
            rm -f "$pjson_f"
            _info "已从文件导入 ${total_n} 条去重域名/规则。"
            local base_fn="${fpath##*/}"
            read -r -p "  请为这条分流规则命名 (默认 ${base_fn%.*}): " r_name
            r_name="${r_name:-${base_fn%.*}}"
            ;;
        3)
            local rurl raw_txt pjson_f total_n
            read -r -p "  请输入远程域名列表 URL (http/https 直链): " rurl
            raw_txt=$(curl -fsSL --max-time 15 "$rurl" 2>/dev/null || true)
            [ -n "$raw_txt" ] || { _error "拉取远程域名列表失败。"; rm -f "$parsed_file"; return 1; }
            pjson_f=$(mktemp)
            printf '%s\n' "$raw_txt" | _parse_domain_lines_to_json > "$pjson_f"
            total_n=$(jq '(.domains|length)+(.full_domains|length)+(.domain_keywords|length)+(.ip_cidrs|length)' "$pjson_f")
            [ "$total_n" -gt 0 ] || { _error "URL 内容中未识别出有效域名。"; rm -f "$parsed_file" "$pjson_f"; return 1; }
            jq --slurpfile p "$pjson_f" '. * $p[0]' "$parsed_file" > "${parsed_file}.2" && mv -f "${parsed_file}.2" "$parsed_file"
            rm -f "$pjson_f"
            _info "已从远程 URL 导入 ${total_n} 条域名。"
            read -r -p "  请为这条分流规则命名 (默认 URL规则-${total_n}条): " r_name
            r_name="${r_name:-URL规则-${total_n}条}"
            ;;
        4)
            echo ""
            echo -e "  ${CYAN}请选择内置分流场景预设：${NC}"
            echo -e "    ${GREEN}[1]${NC} Google 服务 (自动排除 YouTube)  ${DIM}★ 专治 Google 送中且保留 YouTube 直连高速${NC}"
            echo -e "    ${GREEN}[2]${NC} AI 全家桶域名合集 (内置 250 条) ${DIM}★ 含 OpenAI/Claude/Gemini/Antigravity/Cursor 等${NC}"
            echo -e "    ${GREEN}[3]${NC} YouTube 视频媒体                ${DIM}(youtube.com / googlevideo.com / ytimg 等)${NC}"
            echo -e "    ${GREEN}[4]${NC} Google 全系 (含 YouTube)"
            echo -e "    ${GREEN}[5]${NC} OpenAI / ChatGPT (geosite-openai)"
            echo -e "    ${GREEN}[6]${NC} Anthropic / Claude (geosite-anthropic)"
            echo -e "    ${GREEN}[7]${NC} Netflix (geosite-netflix)"
            echo -e "    ${GREEN}[8]${NC} Disney+ (geosite-disney)"
            echo -e "    ${GREEN}[9]${NC} TikTok (geosite-tiktok)"
            echo -e "    ${GREEN}[10]${NC} Telegram 域名集 (geosite-telegram)"
            echo -e "    ${GREEN}[11]${NC} 自定义 sing-geosite 规则集名称 (如 github / spotify / bahamut)"
            local ps
            read -r -p "  请选择预设 [1-11]: " ps
            case "$ps" in
                1)
                    r_preset="google-no-youtube"
                    r_name="Google 服务 (不含 YouTube)"
                    jq '.rule_sets = ["geosite-google"] | .exclude_rule_sets = ["geosite-youtube"]' "$parsed_file" > "${parsed_file}.2" && mv -f "${parsed_file}.2" "$parsed_file"
                    ;;
                2)
                    r_preset="ai-builtin"
                    r_name="AI 服务分流名单 (250域名)"
                    local ai_f
                    ai_f=$(mktemp)
                    _builtin_ai_domains | jq -R 'select(length > 0)' | jq -sc 'unique' > "$ai_f"
                    jq --slurpfile ai "$ai_f" '.domains = $ai[0]' "$parsed_file" > "${parsed_file}.2" && mv -f "${parsed_file}.2" "$parsed_file"
                    rm -f "$ai_f"
                    ;;
                3) r_preset="youtube"; r_name="YouTube 视频"; jq '.rule_sets = ["geosite-youtube"]' "$parsed_file" > "${parsed_file}.2" && mv -f "${parsed_file}.2" "$parsed_file" ;;
                4) r_preset="google-all"; r_name="Google 全系"; jq '.rule_sets = ["geosite-google"]' "$parsed_file" > "${parsed_file}.2" && mv -f "${parsed_file}.2" "$parsed_file" ;;
                5) r_name="OpenAI / ChatGPT"; jq '.rule_sets = ["geosite-openai"]' "$parsed_file" > "${parsed_file}.2" && mv -f "${parsed_file}.2" "$parsed_file" ;;
                6) r_name="Anthropic / Claude"; jq '.rule_sets = ["geosite-anthropic"]' "$parsed_file" > "${parsed_file}.2" && mv -f "${parsed_file}.2" "$parsed_file" ;;
                7) r_name="Netflix"; jq '.rule_sets = ["geosite-netflix"]' "$parsed_file" > "${parsed_file}.2" && mv -f "${parsed_file}.2" "$parsed_file" ;;
                8) r_name="Disney+"; jq '.rule_sets = ["geosite-disney"]' "$parsed_file" > "${parsed_file}.2" && mv -f "${parsed_file}.2" "$parsed_file" ;;
                9) r_name="TikTok"; jq '.rule_sets = ["geosite-tiktok"]' "$parsed_file" > "${parsed_file}.2" && mv -f "${parsed_file}.2" "$parsed_file" ;;
                10) r_name="Telegram"; jq '.rule_sets = ["geosite-telegram"]' "$parsed_file" > "${parsed_file}.2" && mv -f "${parsed_file}.2" "$parsed_file" ;;
                11)
                    local gs_name
                    read -r -p "  请输入 geosite 名称 (无需带 geosite- 前缀，如 spotify): " gs_name
                    gs_name="${gs_name#geosite-}"
                    [[ "$gs_name" =~ ^[a-z0-9@._-]+$ ]] || { _error "名称格式无效"; rm -f "$parsed_file"; return 1; }
                    r_name="Geosite-${gs_name}"
                    jq --arg g "geosite-${gs_name}" '.rule_sets = [$g]' "$parsed_file" > "${parsed_file}.2" && mv -f "${parsed_file}.2" "$parsed_file"
                    ;;
                *) _error "预设编号无效"; rm -f "$parsed_file"; return 1 ;;
            esac
            local custom_rn
            read -r -p "  规则显示名称 (回车默认 [${r_name}]): " custom_rn
            r_name="${custom_rn:-$r_name}"
            ;;
        *) rm -f "$parsed_file"; return 1 ;;
    esac

    # 可选附加排除例外域名
    if [ "$r_preset" != "google-no-youtube" ]; then
        local ex_line
        read -r -p "  可选：需要从该规则中排除哪些例外域名? (逗号分隔，无例外请直接回车): " ex_line
        if [ -n "$ex_line" ]; then
            local ex_json
            ex_json=$(printf '%s\n' "$ex_line" | _parse_domain_lines_to_json | jq -c '.domains')
            jq --argjson ex "$ex_json" '.exclude_domains = (((.exclude_domains // []) + $ex) | unique)' "$parsed_file" > "${parsed_file}.2" \
                && mv -f "${parsed_file}.2" "$parsed_file"
        fi
    fi

    # 选择走哪个出口
    local target_out
    target_out=$(_prompt_select_outbound_target "请选择命中 [${r_name}] 的流量走哪个出口" "1") || {
        rm -f "$parsed_file"; return 1
    }

    # 选择插入优先级位置
    local cur_len pos_in
    cur_len=$(jq '.routing.rules | length' "$STATE_FILE")
    local def_pos=$((cur_len + 1))
    if [ "$cur_len" -gt 0 ]; then
        read -r -p "  插入到第几条优先级位置? [1-${def_pos}] (回车默认 ${def_pos} 追加到末尾，输入 1 置顶): " pos_in
        pos_in="${pos_in:-$def_pos}"
        if [[ ! "$pos_in" =~ ^[0-9]+$ ]] || (( pos_in < 1 || pos_in > def_pos )); then
            pos_in="$def_pos"
        fi
    else
        pos_in=1
    fi

    local rid="rule-$(date +%s)-$RANDOM" tmp_st
    tmp_st=$(mktemp)
    jq --slurpfile rf "$parsed_file" --arg id "$rid" --arg nm "$r_name" --arg pr "$r_preset" \
       --arg out "$target_out" --argjson idx "$((pos_in - 1))" '
        ($rf[0] + {id: $id, name: $nm, enabled: true, preset: $pr, outbound: $out}) as $new_rule
        | (.routing.rules // []) as $arr
        | .routing.rules = ($arr[0:$idx] + [$new_rule] + $arr[$idx:])
    ' "$STATE_FILE" > "$tmp_st"
    rm -f "$parsed_file"

    if _with_lock _apply_state_transaction "$tmp_st" "add_rule"; then
        rm -f "$tmp_st"
        _success "已添加分流规则 #${pos_in} [${r_name}] ──► $(_outbound_display_label "$target_out")！"
        return 0
    fi
    rm -f "$tmp_st"
    return 1
}

_edit_rule_domains_menu() {
    local rlen sel
    rlen=$(jq '.routing.rules | length' "$STATE_FILE")
    [ "$rlen" -eq 0 ] && { _warn "当前没有分流规则。"; return 0; }
    read -r -p "  请输入要查看/编辑域名的规则序号 [1-${rlen}]: " sel
    if [[ ! "$sel" =~ ^[0-9]+$ ]] || (( sel < 1 || sel > rlen )); then
        _error "规则序号无效。"; return 1
    fi
    local idx=$((sel - 1)) rname
    rname=$(jq -r --argjson i "$idx" '.routing.rules[$i].name' "$STATE_FILE")

    while true; do
        local d_cnt ex_cnt rs_str
        d_cnt=$(jq --argjson i "$idx" '(.routing.rules[$i].domains // []) | length' "$STATE_FILE")
        ex_cnt=$(jq --argjson i "$idx" '(.routing.rules[$i].exclude_domains // []) | length' "$STATE_FILE")
        rs_str=$(jq -r --argjson i "$idx" '(.routing.rules[$i].rule_sets // []) | join(", ")' "$STATE_FILE")
        echo ""
        echo -e "  ${CYAN}正在编辑规则 #${sel} [${rname}]${NC}  (域名后缀: ${d_cnt} 条 | 排除域名: ${ex_cnt} 条 | 规则集: ${rs_str:-无})"
        echo -e "    ${GREEN}[1]${NC} 查看该规则包含的域名列表"
        echo -e "    ${GREEN}[2]${NC} 追加新域名到该规则"
        echo -e "    ${GREEN}[3]${NC} 从该规则中移除指定域名"
        echo -e "    ${GREEN}[4]${NC} 从本地 .txt 文件追加/覆盖导入域名"
        echo -e "    ${GREEN}[5]${NC} 追加排除例外域名 (不走该规则的子域名)"
        echo -e "    ${YELLOW}[0]${NC} 完成并返回"
        local ec
        read -r -p "  请选择 [0-5]: " ec
        case "${ec:-0}" in
            0) return 0 ;;
            1)
                echo -e "  ${CYAN}─── 匹配域名列表 (共 ${d_cnt} 条) ───${NC}"
                jq -r --argjson i "$idx" '(.routing.rules[$i].domains // [])[]' "$STATE_FILE" | nl -w4 -s'. ' | head -n 60
                (( d_cnt > 60 )) && echo -e "  ${DIM}... 其余 $((d_cnt - 60)) 条已折叠 ...${NC}"
                if (( ex_cnt > 0 )); then
                    echo -e "  ${YELLOW}─── 排除例外域名 (${ex_cnt} 条) ───${NC}"
                    jq -r --argjson i "$idx" '(.routing.rules[$i].exclude_domains // [])[]' "$STATE_FILE"
                fi
                ;;
            2)
                echo -e "  请输入要追加的域名 (多个用逗号或空格分隔):"
                local add_in add_f tmp_st
                read -r -p "  > " add_in
                [ -z "$add_in" ] && continue
                add_f=$(mktemp)
                printf '%s\n' "$add_in" | _parse_domain_lines_to_json > "$add_f"
                tmp_st=$(mktemp)
                jq --slurpfile af "$add_f" --argjson i "$idx" '
                    .routing.rules[$i].domains = (((.routing.rules[$i].domains // []) + ($af[0].domains // [])) | unique)
                    | .routing.rules[$i].domain_keywords = (((.routing.rules[$i].domain_keywords // []) + ($af[0].domain_keywords // [])) | unique)
                    | .routing.rules[$i].ip_cidrs = (((.routing.rules[$i].ip_cidrs // []) + ($af[0].ip_cidrs // [])) | unique)
                ' "$STATE_FILE" > "$tmp_st"
                rm -f "$add_f"
                _with_lock _apply_state_transaction "$tmp_st" "append_rule_domains" && _success "域名已追加并生效！"
                rm -f "$tmp_st"
                ;;
            3)
                local rem_in rem_f tmp_st
                read -r -p "  请输入要移除的域名 (多个用逗号或空格分隔): " rem_in
                [ -z "$rem_in" ] && continue
                rem_f=$(mktemp)
                printf '%s\n' "$rem_in" | _parse_domain_lines_to_json | jq '.domains' > "$rem_f"
                tmp_st=$(mktemp)
                jq --slurpfile rf "$rem_f" --argjson i "$idx" '
                    .routing.rules[$i].domains = ((.routing.rules[$i].domains // []) - $rf[0])
                ' "$STATE_FILE" > "$tmp_st"
                rm -f "$rem_f"
                _with_lock _apply_state_transaction "$tmp_st" "remove_rule_domains" && _success "指定域名已移除并生效！"
                rm -f "$tmp_st"
                ;;
            4)
                local fp mode_ow pf tmp_st
                read -r -p "  请输入本地 .txt 文件路径: " fp
                [ -f "$fp" ] || { _error "文件不存在: ${fp}"; continue; }
                read -r -p "  导入方式: [1] 追加合并 (默认)  [2] 覆盖替换原有域名列表: " mode_ow
                pf=$(mktemp)
                _parse_domain_lines_to_json < "$fp" > "$pf"
                tmp_st=$(mktemp)
                if [ "${mode_ow:-1}" = "2" ]; then
                    jq --slurpfile p "$pf" --argjson i "$idx" '.routing.rules[$i].domains = ($p[0].domains // [])' "$STATE_FILE" > "$tmp_st"
                else
                    jq --slurpfile p "$pf" --argjson i "$idx" '
                        .routing.rules[$i].domains = (((.routing.rules[$i].domains // []) + ($p[0].domains // [])) | unique)
                    ' "$STATE_FILE" > "$tmp_st"
                fi
                rm -f "$pf"
                _with_lock _apply_state_transaction "$tmp_st" "import_rule_file" && _success "文件域名导入完成并已生效！"
                rm -f "$tmp_st"
                ;;
            5)
                local ex_in exf tmp_st
                read -r -p "  请输入要排除的例外域名 (多个用逗号分隔): " ex_in
                [ -z "$ex_in" ] && continue
                exf=$(mktemp)
                printf '%s\n' "$ex_in" | _parse_domain_lines_to_json | jq '.domains' > "$exf"
                tmp_st=$(mktemp)
                jq --slurpfile ef "$exf" --argjson i "$idx" '
                    .routing.rules[$i].exclude_domains = (((.routing.rules[$i].exclude_domains // []) + $ef[0]) | unique)
                ' "$STATE_FILE" > "$tmp_st"
                rm -f "$exf"
                _with_lock _apply_state_transaction "$tmp_st" "add_rule_exclude" && _success "排除域名已更新并生效！"
                rm -f "$tmp_st"
                ;;
        esac
    done
}

_menu_routing_rules() {
    while true; do
        clear
        echo -e "  ${CYAN}╔═════════════════════════════════════════════════════════════╗${NC}"
        echo -e "  ${CYAN}║            多规则流量分流中心 (按优先级自由编排)            ║${NC}"
        echo -e "  ${CYAN}╚═════════════════════════════════════════════════════════════╝${NC}"
        echo ""
        _print_routing_rules_table
        echo ""
        echo -e "    ${GREEN}[1]${NC} 添加一条新分流规则 ${DIM}(指定域名/文件/预设 -> 指定分流出口)${NC}"
        echo -e "    ${GREEN}[2]${NC} 快捷向导：一键配置「Google(排除YouTube) + AI(250域名)」分流"
        echo -e "    ${GREEN}[3]${NC} 切换某条规则的目标分流出口"
        echo -e "    ${GREEN}[4]${NC} 查看 / 编辑某条规则的域名明细 (追加/删减/文件导入)"
        echo -e "    ${GREEN}[5]${NC} 调整分流规则优先级顺序 (上移/下移/置顶)"
        echo -e "    ${GREEN}[6]${NC} 启用 / 暂停某条分流规则"
        echo -e "    ${GREEN}[7]${NC} 设置默认兜底出口 ${DIM}(未命中规则的其他流量走向，默认 direct 直出)${NC}"
        echo -e "    ${RED}[8]${NC} 删除单条或清空全部分流规则"
        echo -e "    ${YELLOW}[0]${NC} 返回主菜单"
        echo ""
        local ch
        read -r -p "  请选择操作 [0-8]: " ch
        case "${ch:-0}" in
            0) return 0 ;;
            1) _add_rule_interactive; _pause ;;
            2)
                local out_cnt warp_en
                out_cnt=$(jq '.outbounds | length' "$STATE_FILE")
                warp_en=$(jq -r '.warp.enabled // false' "$STATE_FILE")
                if [ "$out_cnt" -eq 0 ] && [ "$warp_en" != "true" ]; then
                    _warn "您尚未导入任何分流出口节点，也未启用 WARP！"
                    _info "请先返回主菜单 [4] 导入落地节点链接（如 ss:// vless:// 等），或在 [6] 开启 WARP。"
                    _pause; continue
                fi
                local chosen_out
                chosen_out=$(_prompt_select_outbound_target "请选择「Google(不含YouTube) + AI(250域名)」要走的分流出口" "0") || { _pause; continue; }
                _apply_quick_google_ai_preset "$chosen_out"
                _pause
                ;;
            3)
                local rlen sel new_out tmp_st
                rlen=$(jq '.routing.rules | length' "$STATE_FILE")
                [ "$rlen" -eq 0 ] && { _warn "暂无规则可修改。"; _pause; continue; }
                read -r -p "  请输入要切换出口的规则序号 [1-${rlen}]: " sel
                if [[ ! "$sel" =~ ^[0-9]+$ ]] || (( sel < 1 || sel > rlen )); then
                    _error "序号无效"; _pause; continue
                fi
                new_out=$(_prompt_select_outbound_target "请选择规则 #${sel} 的新目标出口" "1") || { _pause; continue; }
                tmp_st=$(mktemp)
                jq --argjson i "$((sel - 1))" --arg o "$new_out" '.routing.rules[$i].outbound = $o' "$STATE_FILE" > "$tmp_st"
                _with_lock _apply_state_transaction "$tmp_st" "switch_rule_out" && _success "规则 #${sel} 出口已切换为 $(_outbound_display_label "$new_out")！"
                rm -f "$tmp_st"
                _pause
                ;;
            4) _edit_rule_domains_menu; _pause ;;
            5)
                local rlen from_i to_i tmp_st
                rlen=$(jq '.routing.rules | length' "$STATE_FILE")
                (( rlen < 2 )) && { _warn "至少需要 2 条规则才需调整顺序。"; _pause; continue; }
                read -r -p "  请输入要移动的规则原序号 [1-${rlen}]: " from_i
                read -r -p "  移动到目标优先级位置 [1-${rlen}]: " to_i
                if [[ ! "$from_i" =~ ^[0-9]+$ || ! "$to_i" =~ ^[0-9]+$ ]] || (( from_i < 1 || from_i > rlen || to_i < 1 || to_i > rlen )); then
                    _error "输入的序号超出范围。"; _pause; continue
                fi
                tmp_st=$(mktemp)
                jq --argjson f "$((from_i - 1))" --argjson t "$((to_i - 1))" '
                    (.routing.rules[$f]) as $item
                    | (.routing.rules | del(.[$f])) as $rest
                    | .routing.rules = ($rest[0:$t] + [$item] + $rest[$t:])
                ' "$STATE_FILE" > "$tmp_st"
                _with_lock _apply_state_transaction "$tmp_st" "reorder_rules" && _success "已将原规则 #${from_i} 移动至位置 #${to_i}！"
                rm -f "$tmp_st"
                _pause
                ;;
            6)
                local rlen sel tmp_st
                rlen=$(jq '.routing.rules | length' "$STATE_FILE")
                [ "$rlen" -eq 0 ] && { _warn "暂无分流规则。"; _pause; continue; }
                read -r -p "  请输入要启用/暂停的规则序号 [1-${rlen}]: " sel
                if [[ ! "$sel" =~ ^[0-9]+$ ]] || (( sel < 1 || sel > rlen )); then
                    _error "序号无效"; _pause; continue
                fi
                tmp_st=$(mktemp)
                jq --argjson i "$((sel - 1))" '.routing.rules[$i].enabled = ((.routing.rules[$i].enabled // true) | not)' "$STATE_FILE" > "$tmp_st"
                _with_lock _apply_state_transaction "$tmp_st" "toggle_rule" && _success "规则 #${sel} 启用状态已切换！"
                rm -f "$tmp_st"
                _pause
                ;;
            7)
                local new_final tmp_st
                new_final=$(_prompt_select_outbound_target "请选择默认兜底出口 (未命中任何规则的流量走向)" "0") || { _pause; continue; }
                tmp_st=$(mktemp)
                jq --arg f "$new_final" '.routing.final = $f' "$STATE_FILE" > "$tmp_st"
                _with_lock _apply_state_transaction "$tmp_st" "set_final_out" && _success "默认兜底出口已设为 $(_outbound_display_label "$new_final")！"
                rm -f "$tmp_st"
                _pause
                ;;
            8)
                local rlen
                rlen=$(jq '.routing.rules | length' "$STATE_FILE")
                [ "$rlen" -eq 0 ] && { _warn "当前没有规则可删除。"; _pause; continue; }
                echo -e "    [1] 删除指定序号单条规则    [2] 清空全部分流规则 (恢复全部直出)"
                local dc
                read -r -p "  请选择 [1-2]: " dc
                if [ "$dc" = "1" ]; then
                    local sel tmp_st
                    read -r -p "  请输入要删除的规则序号 [1-${rlen}]: " sel
                    if [[ "$sel" =~ ^[0-9]+$ ]] && (( sel >= 1 && sel <= rlen )); then
                        tmp_st=$(mktemp)
                        jq --argjson i "$((sel - 1))" 'del(.routing.rules[$i])' "$STATE_FILE" > "$tmp_st"
                        _with_lock _apply_state_transaction "$tmp_st" "del_rule" && _success "已删除规则 #${sel}。"
                        rm -f "$tmp_st"
                    fi
                elif [ "$dc" = "2" ]; then
                    if _confirm "确认清空所有自定义分流规则并恢复默认直出?" "N"; then
                        local tmp_st
                        tmp_st=$(mktemp)
                        jq '.routing.rules = [] | .routing.final = "direct"' "$STATE_FILE" > "$tmp_st"
                        _with_lock _apply_state_transaction "$tmp_st" "clear_rules" && _success "已清空所有分流规则。"
                        rm -f "$tmp_st"
                    fi
                fi
                _pause
                ;;
        esac
    done
}

# --- Cloudflare WARP 交互管理菜单 ---
_menu_warp() {
    while true; do
        clear
        local w_en w_v4 w_v6 w_host w_port w_mtu w_res w_strat w_has_key status_str
        w_en=$(jq -r '.warp.enabled // false' "$STATE_FILE")
        w_has_key=$(jq -r 'if (.warp.private_key // "") != "" then "1" else "0" end' "$STATE_FILE")
        w_v4=$(jq -r '.warp.v4 // "172.16.0.2"' "$STATE_FILE")
        w_v6=$(jq -r '.warp.v6 // ""' "$STATE_FILE")
        w_host=$(jq -r '.warp.endpoint_host // "engage.cloudflareclient.com"' "$STATE_FILE")
        w_port=$(jq -r '.warp.endpoint_port // 2408' "$STATE_FILE")
        w_mtu=$(jq -r '.warp.mtu // 1280' "$STATE_FILE")
        w_res=$(jq -c '.warp.reserved // [0,0,0]' "$STATE_FILE")
        w_strat=$(jq -r '.warp.endpoint_strategy // "prefer_ipv4"' "$STATE_FILE")

        if [ "$w_en" = "true" ] && [ "$w_has_key" = "1" ]; then
            status_str="${GREEN}● 已启用 (可作为 [warp-out] 分流出口使用)${NC}"
        elif [ "$w_has_key" = "1" ]; then
            status_str="${YELLOW}◐ 已配置凭据 (当前处于停用状态)${NC}"
        else
            status_str="${DIM}○ 未注册 / 未配置${NC}"
        fi

        echo -e "  ${CYAN}╔═════════════════════════════════════════════════════════════╗${NC}"
        echo -e "  ${CYAN}║         Cloudflare WARP 出站管理 (无内核纯用户态模式)       ║${NC}"
        echo -e "  ${CYAN}╚═════════════════════════════════════════════════════════════╝${NC}"
        echo ""
        echo -e "    当前状态 : ${status_str}"
        echo -e "    对端端点 : ${CYAN}${w_host}:${w_port}${NC}  (解析策略: ${w_strat} | MTU: ${w_mtu})"
        if [ "$w_has_key" = "1" ]; then
            echo -e "    隧道地址 : ${w_v4}/32 , $(_mask_addr "$w_v6")/128  |  Reserved: ${w_res}"
        fi
        echo ""
        echo -e "  ─────────────────────────────────────────────────────────────"
        echo -e "    ${GREEN}[1]${NC} 一键自动申请免费 WARP 账号并启用"
        echo -e "    ${GREEN}[2]${NC} 手动导入已有 WARP / WARP+ WireGuard 参数"
        echo -e "    ${GREEN}[3]${NC} 切换 WARP 对端 Endpoint 地址 / 端口 / MTU ${DIM}(支持 IPv4 / IPv6 端点)${NC}"
        echo -e "    ${GREEN}[4]${NC} 实测 WARP 出口连通性与解锁 IP"
        echo -e "    ${GREEN}[5]${NC} 启用 / 停用 WARP 出口"
        echo -e "    ${YELLOW}[0]${NC} 返回主菜单"
        echo ""
        local ch
        read -r -p "  请选择操作 [0-5]: " ch
        case "${ch:-0}" in
            0) return 0 ;;
            1) _with_lock _warp_auto_register; _pause ;;
            2)
                local m_priv m_v6 m_v4 m_res_in r1=0 r2=0 r3=0 m_ppub
                read -r -p "  请输入 WireGuard 私钥 (PrivateKey, 44位 Base64): " m_priv
                [ -z "$m_priv" ] && continue
                read -r -p "  请输入 WARP 内网 IPv6 地址 (不含 /128，如 2606:4700:110:...): " m_v6
                m_v6="${m_v6%%/*}"
                _is_ipv6 "$m_v6" || { _error "IPv6 地址格式无效"; _pause; continue; }
                read -r -p "  请输入 WARP 内网 IPv4 地址 (默认 172.16.0.2): " m_v4
                m_v4="${m_v4:-172.16.0.2}"; m_v4="${m_v4%%/*}"
                read -r -p "  请输入 Reserved 三字节数组 (如 12,34,56 或留空默认 0,0,0): " m_res_in
                if [[ "$m_res_in" =~ ([0-9]+)[^0-9]+([0-9]+)[^0-9]+([0-9]+) ]]; then
                    r1="${BASH_REMATCH[1]}"; r2="${BASH_REMATCH[2]}"; r3="${BASH_REMATCH[3]}"
                fi
                read -r -p "  对端公钥 Peer PublicKey (直接回车使用官方默认): " m_ppub
                m_ppub="${m_ppub:-$WARP_DEFAULT_PEER_PUBKEY}"

                local tmp_st
                tmp_st=$(mktemp)
                jq --arg pk "$m_priv" --arg v4 "$m_v4" --arg v6 "$m_v6" --arg ppub "$m_ppub" \
                   --argjson r1 "$r1" --argjson r2 "$r2" --argjson r3 "$r3" '
                    .warp = (.warp // {}) * {
                        enabled: true, tag: "warp-out",
                        private_key: $pk, peer_public_key: $ppub,
                        v4: $v4, v6: $v6, reserved: [$r1, $r2, $r3]
                    }
                ' "$STATE_FILE" > "$tmp_st"
                _with_lock _apply_state_transaction "$tmp_st" "warp_manual_import" && _success "WARP 参数已导入并启用！"
                rm -f "$tmp_st"
                _pause
                ;;
            3)
                echo ""
                echo -e "  选择 WARP 对端 Endpoint 预设："
                echo -e "    [1] 官方默认双栈域名 : engage.cloudflareclient.com:2408"
                echo -e "    [2] 官方 IPv4 端点   : 162.159.192.1:2408"
                echo -e "    [3] 官方 IPv6 端点   : 2606:4700:d0::a29f:c001:2408 ${DIM}(适合 IPv6 优质线路 NAT 机器)${NC}"
                echo -e "    [4] 手动输入优选 Endpoint IP/域名与端口"
                local ep_c nh="$w_host" np="$w_port" nst="$w_strat" nmtu
                read -r -p "  请选择 [1-4] (默认 1): " ep_c
                case "${ep_c:-1}" in
                    1) nh="engage.cloudflareclient.com"; np=2408; nst="prefer_ipv4" ;;
                    2) nh="162.159.192.1"; np=2408; nst="ipv4_only" ;;
                    3) nh="2606:4700:d0::a29f:c001"; np=2408; nst="ipv6_only" ;;
                    4)
                        read -r -p "  请输入 Endpoint 主机 (IPv4 / IPv6 不带括号 / 域名): " nh
                        nh="${nh#[}"; nh="${nh%]}"
                        _is_valid_host "$nh" || { _error "主机格式无效"; _pause; continue; }
                        read -r -p "  请输入 Endpoint UDP 端口 (默认 2408): " np
                        np="${np:-2408}"
                        _is_valid_port "$np" || { _error "端口无效"; _pause; continue; }
                        ;;
                esac
                read -r -p "  请输入 WireGuard MTU [1200-1420] (默认 ${w_mtu}，套娃/IPv6 推荐 1280): " nmtu
                nmtu="${nmtu:-$w_mtu}"
                [[ "$nmtu" =~ ^[0-9]+$ ]] && (( nmtu >= 1200 && nmtu <= 1440 )) || nmtu=1280

                local tmp_st
                tmp_st=$(mktemp)
                jq --arg h "$nh" --argjson p "$np" --arg st "$nst" --argjson m "$nmtu" '
                    .warp.endpoint_host = $h | .warp.endpoint_port = $p | .warp.endpoint_strategy = $st | .warp.mtu = $m
                ' "$STATE_FILE" > "$tmp_st"
                _with_lock _apply_state_transaction "$tmp_st" "warp_endpoint" && _success "WARP 端点已更新为 ${nh}:${np} (MTU ${nmtu})！"
                rm -f "$tmp_st"
                _pause
                ;;
            4)
                if [ "$w_en" != "true" ] || [ "$w_has_key" != "1" ]; then
                    _warn "请先注册并启用 WARP 后再执行连通测试。"
                else
                    _test_outbound_connectivity "warp-out" || true
                fi
                _pause
                ;;
            5)
                if [ "$w_has_key" != "1" ]; then
                    _warn "尚未配置 WARP 密钥，请先通过 [1] 自动注册或 [2] 手动导入。"
                    _pause; continue
                fi
                local tmp_st
                tmp_st=$(mktemp)
                if [ "$w_en" = "true" ]; then
                    local ref_w
                    ref_w=$(jq '[.routing.rules[]? | select(.outbound == "warp-out")] | length' "$STATE_FILE")
                    if [ "$ref_w" -gt 0 ] || [ "$(jq -r '.routing.final' "$STATE_FILE")" = "warp-out" ]; then
                        _warn "当前有 ${ref_w} 条规则（或默认出口）正在使用 warp-out，停用后这些规则将自动回退为 direct 直出。"
                        _confirm "确认停用 WARP?" "N" || { rm -f "$tmp_st"; continue; }
                    fi
                    jq '
                        .warp.enabled = false
                        | .routing.rules = ([(.routing.rules // [])[] | if .outbound == "warp-out" then .outbound = "direct" else . end])
                        | if .routing.final == "warp-out" then .routing.final = "direct" else . end
                    ' "$STATE_FILE" > "$tmp_st"
                else
                    jq '.warp.enabled = true' "$STATE_FILE" > "$tmp_st"
                fi
                _with_lock _apply_state_transaction "$tmp_st" "warp_toggle" && _success "WARP 启用状态已更新！"
                rm -f "$tmp_st"
                _pause
                ;;
        esac
    done
}

# --- 服务控制、DNS/镜像/备份回滚、核心与快捷方式管理 ---
_menu_service_control() {
    echo ""
    echo -e "  ${CYAN}─── 服务运行控制 (${INIT_SYSTEM}) ───${NC}"
    echo -e "    ${GREEN}[1]${NC} 启动 / 重启 sing-box 服务"
    echo -e "    ${GREEN}[2]${NC} 停止 sing-box 服务"
    echo -e "    ${GREEN}[3]${NC} 查看服务详细状态与监听端口"
    echo -e "    ${GREEN}[4]${NC} 查看最近 40 行运行日志"
    echo -e "    ${YELLOW}[0]${NC} 返回主菜单"
    local sc
    read -r -p "  请选择 [0-4]: " sc
    case "${sc:-0}" in
        0) return 0 ;;
        1) _service_action restart && _success "sing-box 已成功重启并处于运行状态。" || _error "重启失败，请查看日志。" ;;
        2) _service_action stop && _success "sing-box 已停止。" ;;
        3)
            echo ""
            _service_action status || true
            echo ""
            echo -e "  ${CYAN}当前 sing-box 进程端口监听情况：${NC}"
            if command -v ss >/dev/null 2>&1; then
                ss -tulnp 2>/dev/null | grep -E "sing-box|Local Address" || true
            fi
            ;;
        4)
            echo ""
            if [ "$INIT_SYSTEM" = "systemd" ] && command -v journalctl >/dev/null 2>&1; then
                journalctl -u sing-box -n 40 --no-pager
            elif [ -f "$LOG_FILE" ]; then
                tail -n 40 "$LOG_FILE"
            else
                _warn "未找到日志文件。"
            fi
            ;;
    esac
}

_menu_dns_and_backups() {
    while true; do
        clear
        local cur_dns cur_st cur_srs
        cur_dns=$(jq -r '.settings.dns_server // "local"' "$STATE_FILE")
        cur_st=$(jq -r '.settings.dns_strategy // "prefer_ipv4"' "$STATE_FILE")
        cur_srs=$(jq -r '.settings.srs_base_url // ""' "$STATE_FILE")
        echo -e "  ${CYAN}╔═════════════════════════════════════════════════════════════╗${NC}"
        echo -e "  ${CYAN}║           DNS 栈策略、规则集镜像源与配置快照回滚            ║${NC}"
        echo -e "  ${CYAN}╚═════════════════════════════════════════════════════════════╝${NC}"
        echo ""
        echo -e "    当前上游 DNS : ${CYAN}${cur_dns}${NC}  |  解析 IP 栈策略: ${CYAN}${cur_st}${NC}"
        echo -e "    SRS 规则镜像 : ${CYAN}${cur_srs}${NC}"
        echo ""
        echo -e "    ${GREEN}[1]${NC} 修改上游 DNS 服务器 ${DIM}(local / 1.1.1.1 / 8.8.8.8 / https://1.1.1.1/dns-query)${NC}"
        echo -e "    ${GREEN}[2]${NC} 修改默认出站解析栈偏好 ${DIM}(prefer_ipv4 / prefer_ipv6 / ipv4_only / ipv6_only)${NC}"
        echo -e "    ${GREEN}[3]${NC} 切换 geosite 远程规则集下载源 ${DIM}(jsDelivr 双栈 CDN / GitHub 官方源)${NC}"
        echo -e "    ${GREEN}[4]${NC} 执行 sing-box check 配置预检与路由表预览"
        echo -e "    ${GREEN}[5]${NC} 从历史自动备份快照一键回滚"
        echo -e "    ${YELLOW}[0]${NC} 返回主菜单"
        echo ""
        local ch
        read -r -p "  请选择 [0-5]: " ch
        case "${ch:-0}" in
            0) return 0 ;;
            1)
                echo -e "    [1] 系统本地 local (默认推荐，启用 Go 解析防阻塞)"
                echo -e "    [2] Cloudflare 1.1.1.1 (UDP)"
                echo -e "    [3] Cloudflare DoH (https://1.1.1.1/dns-query)"
                echo -e "    [4] Google 8.8.8.8 (UDP)"
                echo -e "    [5] 自定义输入"
                local dc ndns="$cur_dns" tmp_st
                read -r -p "  请选择 [1-5]: " dc
                case "$dc" in
                    1) ndns="local" ;;
                    2) ndns="1.1.1.1" ;;
                    3) ndns="https://1.1.1.1/dns-query" ;;
                    4) ndns="8.8.8.8" ;;
                    5) read -r -p "  请输入 DNS 地址: " ndns ;;
                    *) continue ;;
                esac
                tmp_st=$(mktemp)
                jq --arg d "$ndns" '.settings.dns_server = $d' "$STATE_FILE" > "$tmp_st"
                _with_lock _apply_state_transaction "$tmp_st" "set_dns" && _success "DNS 已更新为 ${ndns}。"
                rm -f "$tmp_st"; _pause
                ;;
            2)
                echo -e "    [1] prefer_ipv4 (优先 IPv4，适合本机出口统一走 IPv4 的 NAT 机)"
                echo -e "    [2] prefer_ipv6 (优先 IPv6)"
                echo -e "    [3] ipv4_only   (仅解析 IPv4)"
                echo -e "    [4] ipv6_only   (仅解析 IPv6，适合纯 IPv6 VPS)"
                local sc2 nst="$cur_st" tmp_st
                read -r -p "  请选择 [1-4]: " sc2
                case "$sc2" in
                    1) nst="prefer_ipv4" ;;
                    2) nst="prefer_ipv6" ;;
                    3) nst="ipv4_only" ;;
                    4) nst="ipv6_only" ;;
                    *) continue ;;
                esac
                tmp_st=$(mktemp)
                jq --arg s "$nst" '.settings.dns_strategy = $s' "$STATE_FILE" > "$tmp_st"
                _with_lock _apply_state_transaction "$tmp_st" "set_dns_strategy" && _success "解析策略已更新为 ${nst}。"
                rm -f "$tmp_st"; _pause
                ;;
            3)
                echo -e "    [1] jsDelivr 双栈 CDN (${SRS_MIRROR_JSDELIVR}) [推荐: 同时支持 IPv4/IPv6]"
                echo -e "    [2] GitHub 官方 Raw  (${SRS_MIRROR_GITHUB})"
                local mc nmir tmp_st
                read -r -p "  请选择 [1-2]: " mc
                case "$mc" in
                    1) nmir="$SRS_MIRROR_JSDELIVR" ;;
                    2) nmir="$SRS_MIRROR_GITHUB" ;;
                    *) continue ;;
                esac
                tmp_st=$(mktemp)
                jq --arg m "$nmir" '.settings.srs_base_url = $m' "$STATE_FILE" > "$tmp_st"
                _with_lock _apply_state_transaction "$tmp_st" "set_srs_mirror" && _success "SRS 镜像源已更新。"
                rm -f "$tmp_st"; _pause
                ;;
            4)
                echo ""
                if _preflight_check_config "$CONFIG_FILE"; then
                    _success "当前配置文件通过校验 (${CONFIG_FILE})！"
                else
                    _error "当前配置文件校验失败！"
                fi
                echo -e "  ${CYAN}当前编译后的 config.json 路由与出站摘要：${NC}"
                jq '{outbounds: [.outbounds[]? | {tag, type}], endpoints: [.endpoints[]? | {tag, type}], route_final: .route.final, route_rules_count: (.route.rules | length)}' "$CONFIG_FILE" 2>/dev/null || true
                _pause
                ;;
            5)
                local snaps=() d idx=1
                while IFS= read -r d; do
                    [ -d "$d" ] && snaps+=("$d")
                done < <(ls -1dt "${BACKUP_DIR}"/* 2>/dev/null || true)
                if [ "${#snaps[@]}" -eq 0 ]; then
                    _warn "暂无可用备份快照。"; _pause; continue
                fi
                echo ""
                echo -e "  ${CYAN}可用备份快照（按时间倒序）：${NC}"
                for d in "${snaps[@]}"; do
                    echo -e "    ${GREEN}[${idx}]${NC} ${d##*/}"
                    idx=$((idx + 1))
                done
                local pick
                read -r -p "  请选择要恢复的快照编号 [1-${#snaps[@]}] (输入 0 取消): " pick
                [[ "${pick:-0}" == "0" ]] && continue
                if [[ "$pick" =~ ^[0-9]+$ ]] && (( pick >= 1 && pick <= ${#snaps[@]} )); then
                    local chosen="${snaps[$((pick - 1))]}"
                    if _confirm "确认回滚配置至快照 [${chosen##*/}]?" "N"; then
                        [ -f "$chosen/config.json" ] && cp -pf "$chosen/config.json" "$CONFIG_FILE"
                        [ -f "$chosen/sbn_state.json" ] && cp -pf "$chosen/sbn_state.json" "$STATE_FILE"
                        _sync_existing_inbounds_meta
                        [ -x "$SINGBOX_BIN" ] && _service_action restart || true
                        _success "已成功回滚至快照 [${chosen##*/}]！"
                    fi
                fi
                _pause
                ;;
        esac
    done
}

_install_shortcut() {
    local target_bin="${1:-$SHORTCUT_BIN}"
    [ "$DRY_RUN" = "1" ] && return 0
    local self_path
    self_path=$(readlink -f "$0" 2>/dev/null || realpath "$0" 2>/dev/null || echo "$0")
    if [ -f "$self_path" ] && [[ "$self_path" != /dev/fd/* && "$self_path" != /proc/* ]]; then
        if [ "$self_path" != "$target_bin" ]; then
            cp -pf "$self_path" "$target_bin" 2>/dev/null && chmod 755 "$target_bin" 2>/dev/null || true
        fi
    elif [ ! -x "$target_bin" ]; then
        local tmp_dl
        tmp_dl=$(mktemp /tmp/sbn-self.XXXXXX 2>/dev/null) || return 0
        if curl -fsSL --max-time 15 "$SCRIPT_RAW_URL" -o "$tmp_dl" 2>/dev/null \
            || curl -fsSL --max-time 15 "$SCRIPT_CDN_URL" -o "$tmp_dl" 2>/dev/null; then
            if head -n 1 "$tmp_dl" | grep -q "bash" && bash -n "$tmp_dl" 2>/dev/null; then
                mv -f "$tmp_dl" "$target_bin" && chmod 755 "$target_bin" 2>/dev/null || true
            fi
        fi
        rm -f "$tmp_dl" 2>/dev/null || true
    fi
}

_update_self_script() {
    _info "正在从 GitHub 获取最新版 sb-nat.sh..."
    local tmp_dl
    tmp_dl=$(mktemp /tmp/sbn-update.XXXXXX) || return 1
    if ! curl -fsSL --max-time 15 "$SCRIPT_RAW_URL" -o "$tmp_dl" 2>/dev/null \
        && ! curl -fsSL --max-time 15 "$SCRIPT_CDN_URL" -o "$tmp_dl" 2>/dev/null; then
        _error "下载最新脚本失败，请检查服务器网络连接。"
        rm -f "$tmp_dl"
        return 1
    fi
    sed -i 's/\r$//' "$tmp_dl" 2>/dev/null || true
    if ! head -n 1 "$tmp_dl" | grep -q "bash" || ! bash -n "$tmp_dl" 2>/dev/null; then
        _error "下载的脚本语法校验未通过，已放弃更新。"
        rm -f "$tmp_dl"
        return 1
    fi
    if [ "$DRY_RUN" = "1" ]; then
        _success "[DRY-RUN] 最新脚本下载并语法校验通过。"
        rm -f "$tmp_dl"
        return 0
    fi
    chmod 755 "$tmp_dl"
    mv -f "$tmp_dl" "$SHORTCUT_BIN" || { rm -f "$tmp_dl"; _error "更新 ${SHORTCUT_BIN} 失败。"; return 1; }
    local self_path
    self_path=$(readlink -f "$0" 2>/dev/null || echo "")
    if [ -n "$self_path" ] && [ -f "$self_path" ] && [ "$self_path" != "$SHORTCUT_BIN" ]; then
        cp -pf "$SHORTCUT_BIN" "$self_path" 2>/dev/null || true
    fi
    _success "脚本已更新至最新版本！重新运行 sbn 即可生效。"
    return 0
}

_menu_core_and_system() {
    echo ""
    echo -e "  ${CYAN}─── 核心管理、存量接管与脚本更新 ───${NC}"
    echo -e "    ${GREEN}[1]${NC} 安装 / 更新官方 sing-box 最新稳定版核心"
    echo -e "    ${GREEN}[2]${NC} 重新扫描并同步存量 config.json 入站节点 ${DIM}(兼容 singbox-lite)${NC}"
    echo -e "    ${GREEN}[3]${NC} 安装/绑定快捷命令 ${GREEN}sbn${NC} (可选同时绑定为 ${GREEN}sb${NC})"
    echo -e "    ${GREEN}[4]${NC} 在线更新本管理脚本 (${GITHUB_REPO})"
    echo -e "    ${RED}[5]${NC} 卸载本管理面板 (可选保留存量 sing-box 节点配置)"
    echo -e "    ${YELLOW}[0]${NC} 返回主菜单"
    local cc
    read -r -p "  请选择 [0-5]: " cc
    case "${cc:-0}" in
        0) return 0 ;;
        1) _with_lock _install_or_update_singbox_core ;;
        2)
            _sync_existing_inbounds_meta
            _success "已完成存量入站节点扫描与元数据同步（共 $(jq '.inbounds | length' "$CONFIG_FILE" 2>/dev/null || echo 0) 个节点）。"
            ;;
        3)
            _install_shortcut "$SHORTCUT_BIN"
            _success "已安装快捷命令: sbn (以后直接输入 sbn 即可打开面板)。"
            if _confirm "是否同时将 /usr/local/bin/sb 也绑定为本面板? (若您仍需混用旧版 singbox-lite 请选 N)" "N"; then
                [ -f /usr/local/bin/sb ] && cp -pf /usr/local/bin/sb /usr/local/bin/sb.old.bak 2>/dev/null || true
                _install_shortcut "/usr/local/bin/sb"
                _success "已将 sb 绑定至本面板（原 sb 已备份为 /usr/local/bin/sb.old.bak）。"
            fi
            ;;
        4)
            _update_self_script
            ;;
        5)
            echo ""
            _warn "即将移除本面板快捷命令 (/usr/local/bin/sbn) 与分流状态文件。"
            if _confirm "是否仅移除本面板并【保留】正在运行的 sing-box 服务与现有入站节点?" "Y"; then
                rm -f "$SHORTCUT_BIN" "$STATE_FILE"
                _success "已移除 sbn 面板扩展状态，原有 sing-box 核心与节点保持运行。"
                exit 0
            elif _confirm "高危确认：是否【彻底停止并卸载】sing-box 服务、核心与全部配置?" "N"; then
                _service_action stop >/dev/null 2>&1 || true
                [ "$INIT_SYSTEM" = "systemd" ] && systemctl disable sing-box >/dev/null 2>&1 && rm -f "$SERVICE_FILE" && systemctl daemon-reload >/dev/null 2>&1 || true
                [ "$INIT_SYSTEM" = "openrc" ] && rc-update del sing-box default >/dev/null 2>&1 && rm -f "$SERVICE_FILE" || true
                rm -rf "$SINGBOX_DIR" "$RUNTIME_DIR" "$SINGBOX_BIN" "$SHORTCUT_BIN"
                _success "sing-box 与配置已彻底卸载。"
                exit 0
            fi
            ;;
    esac
}

# --- 整洁主面板 TUI ---
_main_menu() {
    _check_root
    _detect_init_system
    _ensure_dependencies || exit 1
    _init_state_and_config
    _install_shortcut "$SHORTCUT_BIN"

    while true; do
        clear
        local os_str sb_ver_str svc_badge in_cnt out_cnt warp_badge active_rules total_rules final_disp
        os_str=$(_get_os_pretty_name)
        if [ -x "$SINGBOX_BIN" ]; then
            sb_ver_str="v$("$SINGBOX_BIN" version 2>/dev/null | head -n1 | awk '{print $3}')"
            if _is_service_running; then
                svc_badge="${GREEN}● 运行中${NC}"
            else
                svc_badge="${RED}○ 已停止${NC}"
            fi
        else
            sb_ver_str="未安装"
            svc_badge="${YELLOW}○ 待安装核心${NC}"
        fi

        in_cnt=$(jq '.inbounds | length' "$CONFIG_FILE" 2>/dev/null || echo 0)
        out_cnt=$(jq '.outbounds | length' "$STATE_FILE" 2>/dev/null || echo 0)
        if [ "$(jq -r '.warp.enabled // false' "$STATE_FILE" 2>/dev/null)" = "true" ]; then
            warp_badge="${GREEN}● 已启用${NC}"
        elif [ "$(jq -r '(.warp.private_key // "") != ""' "$STATE_FILE" 2>/dev/null)" = "true" ]; then
            warp_badge="${YELLOW}◐ 待启用${NC}"
        else
            warp_badge="${DIM}○ 未启用${NC}"
        fi
        total_rules=$(jq '.routing.rules | length' "$STATE_FILE" 2>/dev/null || echo 0)
        active_rules=$(jq '[.routing.rules[]? | select((.enabled // true) == true)] | length' "$STATE_FILE" 2>/dev/null || echo 0)
        final_disp=$(_outbound_display_label "$(jq -r '.routing.final // "direct"' "$STATE_FILE" 2>/dev/null || echo "direct")")

        echo -e "${CYAN}"
        echo '   ____  _             ____              _   _    _  _____ '
        echo '  / ___|(_)_ __   __ _| __ )  _____  __ | \ | |  / \|_   _|'
        echo '  \___ \| | '\''_ \ / _` |  _ \ / _ \ \/ / |  \| | / _ \ | |  '
        echo '   ___) | | | | | (_| | |_) | (_) >  <  | |\  |/ ___ \| |  '
        echo '  |____/|_|_| |_|\__, |____/ \___/_/\_\ |_| \_/_/   \_\_|  '
        echo '                 |___/       Lightweight Route & WARP Panel'
        echo -e "${NC}"
        echo -e "  ${CYAN}╔═══════════════════════════════════════════════════════════╗${NC}"
        echo -e "  ${CYAN}║         sing-box 轻量节点与分流管理面板  v${SCRIPT_VERSION}          ║${NC}"
        echo -e "  ${CYAN}╚═══════════════════════════════════════════════════════════╝${NC}"
        echo -e "  系统环境 : ${CYAN}${os_str}${NC} (${INIT_SYSTEM})"
        echo -e "  核心状态 : sing-box ${CYAN}${sb_ver_str}${NC} ${svc_badge}   |   快捷命令: ${GREEN}sbn${NC}"
        echo -e "  节点概览 : 入站 ${GREEN}${in_cnt}${NC} 个  |  分流出口 ${GREEN}${out_cnt}${NC} 个  |  WARP: ${warp_badge}"
        echo -e "  分流策略 : ${GREEN}${active_rules}${NC}/${total_rules} 条规则生效  |  默认兜底: ${CYAN}${final_disp}${NC}"
        echo -e "  ─────────────────────────────────────────────────────────────"
        echo -e "  ${CYAN}【入站节点】${NC}"
        echo -e "    ${GREEN}[1]${NC} 添加入站节点              ${GREEN}[2]${NC} 查看节点与分享链接"
        echo -e "    ${GREEN}[3]${NC} 修改 / 删除入站节点"
        echo ""
        echo -e "  ${CYAN}【分流与 WARP】${NC}"
        echo -e "    ${GREEN}[4]${NC} 分流出口管理 ${DIM}(导入 SS/VLESS/HY2/Trojan/VMess/SOCKS5 等多出口)${NC}"
        echo -e "    ${GREEN}[5]${NC} 分流规则管理 ${DIM}(多条自定义域名分流 / Google去送中 / AI分流)${NC}"
        echo -e "    ${GREEN}[6]${NC} Cloudflare WARP 管理 ${DIM}(一键注册 / IPv4&IPv6端点 / 连通测试)${NC}"
        echo ""
        echo -e "  ${CYAN}【服务与系统】${NC}"
        echo -e "    ${GREEN}[7]${NC} 服务控制 ${DIM}(启动 / 重启 / 停止 / 状态 / 日志)${NC}"
        echo -e "    ${GREEN}[8]${NC} DNS 策略 / 规则镜像源 / 配置预检与备份回滚"
        echo -e "    ${GREEN}[9]${NC} 核心安装更新 / 存量节点同步 / 快捷命令与卸载"
        echo -e "  ─────────────────────────────────────────────────────────────"
        echo -e "    ${YELLOW}[0]${NC} 退出面板"
        echo ""

        local choice
        read -r -p "  请输入菜单编号 [0-9]: " choice
        case "${choice:-}" in
            1) _menu_add_inbound; _pause ;;
            2) _menu_view_inbounds; _pause ;;
            3) _menu_modify_or_delete_inbound; _pause ;;
            4) _menu_outbounds ;;
            5) _menu_routing_rules ;;
            6) _menu_warp ;;
            7) _menu_service_control; _pause ;;
            8) _menu_dns_and_backups ;;
            9) _menu_core_and_system; _pause ;;
            0|q|Q) echo ""; exit 0 ;;
            *) _error "请输入 0-9 之间的有效选项。"; sleep 0.8 ;;
        esac
    done
}

# --- 非交互式 CLI 接口（便于远程脚本化运维、自动化测试与 --dry-run 预检） ---
_print_cli_help() {
    cat << EOF
用法: bash sb-nat.sh [全局选项] [子命令] [参数...]
  (不带任何参数直接运行将进入交互式 TUI 管理面板)

全局选项:
  --dry-run                          仅编译并执行 sing-box check 预检，不实际改写配置或重启服务

子命令:
  status                             查看服务、入站、分流出口与分流规则摘要
  list-outbounds                     列出所有已导入的分流出口节点
  list-rules                         按匹配优先级顺序列出所有分流规则
  import-outbound <URI> [名称]       导入一条第三方分流出口链接 (ss/vless/trojan/vmess/hy2/tuic/anytls/socks5/http)
  preset-google-ai <出口tag>         一键应用「#1 Google(不含YouTube) + #2 AI(内置250域名)」至指定出口tag，其余直出
  add-rule-file <名称> <txt路径> <出口tag>
                                     从域名列表文件创建一条分流规则并指向指定出口tag
  set-final <出口tag>                设置未命中规则流量的默认兜底出口 (如 direct / warp-out / out-1)
  warp-register                      一键自动注册免费 Cloudflare WARP 并启用为 warp-out
  test-outbound <出口tag>            实测指定出口 (如 out-1 或 warp-out) 的连通性与落地地区
  check                              编译并调用 sing-box check 验证当前完整配置
  update                             从 GitHub 在线更新本管理脚本
  help                               显示本帮助说明
EOF
}

_cli_entry() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --dry-run)
                DRY_RUN=1
                shift
                ;;
            help|-h|--help)
                _print_cli_help
                exit 0
                ;;
            *)
                break
                ;;
        esac
    done

    if [ $# -eq 0 ]; then
        _main_menu
        exit 0
    fi

    local subcmd="$1"
    shift
    _check_root
    _detect_init_system
    _ensure_dependencies || exit 1
    _init_state_and_config

    case "$subcmd" in
        status)
            _print_outbounds_table 0
            echo ""
            _print_routing_rules_table
            ;;
        list-outbounds)
            _print_outbounds_table 0
            ;;
        list-rules)
            _print_routing_rules_table
            ;;
        import-outbound)
            [ $# -ge 1 ] || { _error "缺少节点链接参数。用法: sbn import-outbound <URI> [名称]"; exit 1; }
            _import_outbound_uri_noninteractive "$1" "${2:-}"
            ;;
        preset-google-ai)
            [ $# -ge 1 ] || { _error "缺少目标出口 tag 参数（如 out-1 或 warp-out）。"; exit 1; }
            _apply_quick_google_ai_preset "$1"
            ;;
        add-rule-file)
            [ $# -ge 3 ] || { _error "用法: sbn add-rule-file <规则名> <域名txt文件> <目标出口tag>"; exit 1; }
            local rnm="$1" rfile="$2" rout="$3" pf tmp_st
            [ -f "$rfile" ] || { _error "域名文件不存在: $rfile"; exit 1; }
            pf=$(mktemp)
            _parse_domain_lines_to_json < "$rfile" > "$pf"
            tmp_st=$(mktemp)
            jq --slurpfile p "$pf" --arg id "rule-$(date +%s)" --arg nm "$rnm" --arg out "$rout" '
                .routing.rules = ((.routing.rules // []) + [($p[0] + {
                    id: $id, name: $nm, enabled: true, preset: "",
                    rule_sets: [], exclude_rule_sets: [], exclude_domains: [],
                    outbound: $out
                })])
            ' "$STATE_FILE" > "$tmp_st"
            rm -f "$pf"
            _with_lock _apply_state_transaction "$tmp_st" "cli_add_rule_file"
            local rc=$?
            rm -f "$tmp_st"
            [ "$rc" -eq 0 ] && _success "已从文件 [${rfile}] 添加规则 [${rnm}] -> ${rout}！"
            exit "$rc"
            ;;
        set-final)
            [ $# -ge 1 ] || { _error "用法: sbn set-final <direct|warp-out|out-N>"; exit 1; }
            local tmp_st
            tmp_st=$(mktemp)
            jq --arg f "$1" '.routing.final = $f' "$STATE_FILE" > "$tmp_st"
            _with_lock _apply_state_transaction "$tmp_st" "cli_set_final"
            local rc=$?
            rm -f "$tmp_st"
            [ "$rc" -eq 0 ] && _success "默认兜底出口已设为 $1"
            exit "$rc"
            ;;
        warp-register)
            _with_lock _warp_auto_register
            ;;
        test-outbound)
            [ $# -ge 1 ] || { _error "用法: sbn test-outbound <out-1|warp-out|direct>"; exit 1; }
            _test_outbound_connectivity "$1"
            ;;
        update)
            _update_self_script
            ;;
        check)
            local tmp_c
            tmp_c=$(mktemp)
            _compile_config_to_file "$STATE_FILE" "$CONFIG_FILE" "$tmp_c" || { rm -f "$tmp_c"; exit 1; }
            if _preflight_check_config "$tmp_c"; then
                _success "配置编译与 sing-box check 校验通过！"
                rm -f "$tmp_c"
                exit 0
            else
                _error "配置校验未通过！"
                rm -f "$tmp_c"
                exit 1
            fi
            ;;
        *)
            _error "未知子命令: ${subcmd}"
            _print_cli_help
            exit 1
            ;;
    esac
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    _cli_entry "$@"
fi
