<#
.SYNOPSIS
    通过 Windows 内置 OpenSSH (scp / ssh) 将 sb-nat.sh 安全推送并安装至远程 NAT / VPS 服务器。
.DESCRIPTION
    支持非标 NAT SSH 映射端口、IPv4 / IPv6 地址、私钥认证以及 -DryRun 预演模式。
    所有连接参数均通过命令行或本地未追踪配置传入，仓库内不硬编码任何真实服务器地址或凭据。
.EXAMPLE
    .\tools\push-to-nat.ps1 -HostName "203.0.113.10" -Port 22022 -DryRun
    .\tools\push-to-nat.ps1 -HostName "2001:db8::1" -Port 22 -IdentityFile "$HOME\.ssh\id_ed25519"
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true, HelpMessage = "目标服务器 IPv4、IPv6（无需方括号）或域名")]
    [string]$HostName,

    [Parameter(Mandatory = $false)]
    [ValidateRange(1, 65535)]
    [int]$Port = 22,

    [Parameter(Mandatory = $false)]
    [string]$User = "root",

    [Parameter(Mandatory = $false)]
    [string]$IdentityFile = "",

    [Parameter(Mandatory = $false)]
    [string]$RemotePath = "/usr/local/bin/sbn",

    [Parameter(Mandatory = $false)]
    [switch]$DryRun
)

$ErrorActionPreference = "Stop"
$RepoRoot = Split-Path -Parent $PSScriptRoot
$ScriptPath = Join-Path $RepoRoot "sb-nat.sh"

if (-not (Test-Path $ScriptPath)) {
    throw "未找到主脚本文件: $ScriptPath"
}

# 确保上传前为纯 UTF-8 无 BOM + LF 换行符
$rawText = [System.IO.File]::ReadAllText($ScriptPath, [System.Text.Encoding]::UTF8)
if ($rawText.Contains("`r")) {
    $lfText = $rawText.Replace("`r`n", "`n").Replace("`r", "`n")
    [System.IO.File]::WriteAllText($ScriptPath, $lfText, (New-Object System.Text.UTF8Encoding($false)))
}

$CleanHost = $HostName.Trim('[', ']')
$ScpHost = if ($CleanHost.Contains(":")) { "[$CleanHost]" } else { $CleanHost }

$CommonOpts = @(
    "-o", "ConnectTimeout=10",
    "-o", "ServerAliveInterval=15",
    "-o", "ServerAliveCountMax=3"
)
if ($IdentityFile -ne "") {
    if (-not (Test-Path $IdentityFile)) {
        throw "指定的私钥文件不存在: $IdentityFile"
    }
    $CommonOpts += @("-i", $IdentityFile)
}

$RemoteTmp = "/tmp/sb-nat.upload.sh"
$ScpArgs = @("-P", "$Port") + $CommonOpts + @($ScriptPath, "${User}@${ScpHost}:${RemoteTmp}")
$RemoteInstallCmd = "chmod 755 '$RemoteTmp' && mv -f '$RemoteTmp' '$RemotePath' && '$RemotePath' --dry-run check"
$SshArgs = @("-p", "$Port") + $CommonOpts + @("${User}@${CleanHost}", $RemoteInstallCmd)

if ($DryRun) {
    Write-Host "[DRY-RUN] 拟执行 SCP 上传命令:" -ForegroundColor Cyan
    Write-Host "  scp $($ScpArgs -join ' ')"
    Write-Host "[DRY-RUN] 拟执行 SSH 原子安装与预检命令:" -ForegroundColor Cyan
    Write-Host "  ssh $($SshArgs -join ' ')"
    exit 0
}

Write-Host "[1/2] 正在通过 SCP 上传 sb-nat.sh 至 ${User}@${ScpHost}:${RemoteTmp} (SSH 端口: $Port)..." -ForegroundColor Cyan
& scp @ScpArgs
if ($LASTEXITCODE -ne 0) {
    throw "SCP 上传失败 (退出码: $LASTEXITCODE)"
}

Write-Host "[2/2] 正在远程原子安装至 $RemotePath 并执行配置兼容性预检..." -ForegroundColor Cyan
& ssh @SshArgs
if ($LASTEXITCODE -ne 0) {
    throw "远程安装或预检失败 (退出码: $LASTEXITCODE)"
}

Write-Host "部署完成！现在可在 Termius 或 SSH 终端中直接输入 'sbn' 启动管理面板。" -ForegroundColor Green
