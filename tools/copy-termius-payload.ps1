<#
.SYNOPSIS
    生成可直接粘贴进已连接的 Termius SSH 终端的自解压安装命令，并自动复制到 Windows 剪贴板。
.DESCRIPTION
    将 sb-nat.sh 使用 Gzip 压缩并按每行 76 字符标准宽度编码为 Base64（避免触发 Linux PTY 单行 4095 字节上限），
    运行本脚本后直接在已打开的 Termius 终端按 Ctrl+V / 右键粘贴即可完成 /usr/local/bin/sbn 部署。
#>
[CmdletBinding()]
param(
    [switch]$PrintOnly
)

$ErrorActionPreference = "Stop"
$RepoRoot = Split-Path -Parent $PSScriptRoot
$ScriptPath = Join-Path $RepoRoot "sb-nat.sh"

$rawText = [System.IO.File]::ReadAllText($ScriptPath, [System.Text.Encoding]::UTF8)
$lfBytes = [System.Text.Encoding]::UTF8.GetBytes($rawText.Replace("`r`n", "`n").Replace("`r", "`n"))

$ms = New-Object System.IO.MemoryStream
$gz = New-Object System.IO.Compression.GZipStream($ms, [System.IO.Compression.CompressionMode]::Compress, $true)
$gz.Write($lfBytes, 0, $lfBytes.Length)
$gz.Close()
$b64Wrapped = [Convert]::ToBase64String($ms.ToArray(), [Base64FormattingOptions]::InsertLineBreaks).Replace("`r`n", "`n")
$ms.Dispose()

$payload = @"
base64 -d << 'SBN_PAYLOAD_EOF' | gunzip > /usr/local/bin/sbn && chmod 755 /usr/local/bin/sbn && echo "[OK] 已安装至 /usr/local/bin/sbn，输入 sbn 即可打开面板！"
$b64Wrapped
SBN_PAYLOAD_EOF
"@

if ($PrintOnly) {
    Write-Output $payload
} else {
    Set-Clipboard -Value $payload
    Write-Host "已将 Termius 一键粘贴部署指令复制到剪贴板！（压缩后大小: $([Math]::Round($payload.Length / 1024, 1)) KB）" -ForegroundColor Green
    Write-Host "请直接切换到已连上服务器的 Termius 终端窗口，粘贴并回车，随后输入 sbn 即可打开面板。" -ForegroundColor Cyan
}
