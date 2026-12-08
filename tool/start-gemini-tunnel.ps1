<#
.SYNOPSIS
    通过 Cloudflare Tunnel 将本地 gemini-web2api-go（默认 8083 端口）暴露为公网 HTTPS 接口，供《记得 · Letterbook》使用。
    默认以 Docker 常驻容器模式（--restart unless-stopped）启动免费 Quick Tunnel（*.trycloudflare.com），不依赖终端或会话窗口；
    若 .env.tunnel 中配置了 Named Tunnel 凭据，则自动切换为固定域名模式。
#>
[CmdletBinding()]
param(
    [string]$EnvFile = "",
    [switch]$Quick,
    [switch]$Restart,
    [switch]$Stop
)

$ErrorActionPreference = "Stop"

if (-not $EnvFile) {
    $scriptDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
    $EnvFile = Join-Path (Split-Path -Parent $scriptDir) ".env.tunnel"
}

function Load-DotEnv {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) {
        return
    }
    foreach ($rawLine in Get-Content -LiteralPath $Path -Encoding UTF8) {
        $line = $rawLine.Trim()
        if (-not $line -or $line.StartsWith("#")) {
            continue
        }
        $eqIdx = $line.IndexOf("=")
        if ($eqIdx -lt 1) {
            continue
        }
        $key = $line.Substring(0, $eqIdx).Trim()
        $val = $line.Substring($eqIdx + 1).Trim()
        if (($val.StartsWith('"') -and $val.EndsWith('"')) -or ($val.StartsWith("'") -and $val.EndsWith("'"))) {
            $val = $val.Substring(1, $val.Length - 2)
        }
        if (-not [Environment]::GetEnvironmentVariable($key)) {
            [Environment]::SetEnvironmentVariable($key, $val, "Process")
        }
    }
}

function Resolve-CloudflaredPath {
    $cmd = Get-Command cloudflared -ErrorAction SilentlyContinue
    if ($cmd) {
        return $cmd.Source
    }
    $candidates = @(
        "$env:ProgramFiles\cloudflared\cloudflared.exe",
        "${env:ProgramFiles(x86)}\cloudflared\cloudflared.exe",
        "$env:LOCALAPPDATA\Microsoft\WinGet\Links\cloudflared.exe",
        "$env:USERPROFILE\scoop\shims\cloudflared.exe"
    )
    foreach ($candidate in $candidates) {
        if ($candidate -and (Test-Path -LiteralPath $candidate)) {
            return $candidate
        }
    }
    return $null
}

function Test-LocalPort {
    param([int]$Port)
    $client = New-Object System.Net.Sockets.TcpClient
    try {
        $async = $client.BeginConnect("127.0.0.1", $Port, $null, $null)
        if ($async.AsyncWaitHandle.WaitOne(1500, $false)) {
            $client.EndConnect($async)
            return $true
        }
        return $false
    } catch {
        return $false
    } finally {
        $client.Close()
    }
}

function Get-DockerQuickTunnelUrl {
    param([string]$ContainerName)
    $prev = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        $logs = & docker logs $ContainerName 2>&1
    } finally {
        $ErrorActionPreference = $prev
    }
    $latestUrl = $null
    foreach ($entry in $logs) {
        $text = "$entry"
        if ($text -match 'https://[a-z0-9-]+\.trycloudflare\.com') {
            $latestUrl = $Matches[0]
        }
    }
    return $latestUrl
}

function Show-QuickTunnelBanner {
    param(
        [string]$TunnelUrl,
        [string]$ContainerName
    )
    Write-Host ""
    Write-Host "============================================================" -ForegroundColor Green
    Write-Host " Cloudflare Quick Tunnel (Docker 常驻模式) 已就绪！" -ForegroundColor Green
    Write-Host " Letterbook「设置 → 自定义 HTTPS 兼容接口」请填写：" -ForegroundColor Cyan
    Write-Host "   接口基础地址 : $TunnelUrl/v1" -ForegroundColor Green
    Write-Host "   API Key      : 与本地 gemini-web2api-go 配置保持一致" -ForegroundColor Green
    Write-Host " 容器名称       : $ContainerName (--restart unless-stopped)" -ForegroundColor Gray
    Write-Host " 查看当前地址   : npm run tunnel:gemini" -ForegroundColor Gray
    Write-Host " 停止隧道容器   : powershell -ExecutionPolicy Bypass -File tool/start-gemini-tunnel.ps1 -Stop" -ForegroundColor Gray
    Write-Host " （注意：关闭此窗口不会停止隧道；仅当重启容器或电脑时公网地址会变化）" -ForegroundColor Yellow
    Write-Host "============================================================" -ForegroundColor Green
    Write-Host ""
}

Load-DotEnv -Path $EnvFile

$port = 8083
if ($env:GEMINI_LOCAL_PORT -and ($env:GEMINI_LOCAL_PORT -as [int])) {
    $port = [int]$env:GEMINI_LOCAL_PORT
}

$tunnelContainer = if ($env:GEMINI_TUNNEL_CONTAINER) { $env:GEMINI_TUNNEL_CONTAINER.Trim() } else { "gemini-tunnel" }
$targetContainer = if ($env:GEMINI_CONTAINER_NAME) { $env:GEMINI_CONTAINER_NAME.Trim() } else { "gemini-web2api" }
$tunnelImage = if ($env:GEMINI_TUNNEL_IMAGE) { $env:GEMINI_TUNNEL_IMAGE.Trim() } else { "cloudflare/cloudflared:latest" }

if ($Stop) {
    $dockerCmd = Get-Command docker -ErrorAction SilentlyContinue
    if (-not $dockerCmd) {
        Write-Host "[错误] 未检测到 docker 命令。" -ForegroundColor Red
        exit 1
    }
    $prev = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    & docker rm -f $tunnelContainer 2>&1 | Out-Null
    $code = $LASTEXITCODE
    $ErrorActionPreference = $prev
    if ($code -eq 0) {
        Write-Host "[OK] 已停止并移除容器 $tunnelContainer。" -ForegroundColor Green
    } else {
        Write-Host "[提示] 容器 $tunnelContainer 不存在或已停止。" -ForegroundColor Yellow
    }
    exit 0
}

$token = $env:CLOUDFLARE_TUNNEL_TOKEN
$tunnelConfig = $env:CLOUDFLARE_TUNNEL_CONFIG
$tunnelName = $env:CLOUDFLARE_TUNNEL_NAME

if (-not $Quick -and ($token -or $tunnelName)) {
    $cloudflared = Resolve-CloudflaredPath
    if (-not $cloudflared) {
        Write-Host "[错误] Named Tunnel 模式需要本机安装 cloudflared 可执行文件。" -ForegroundColor Red
        Write-Host "请先运行以下命令安装后重试：" -ForegroundColor Yellow
        Write-Host "  winget install --id Cloudflare.cloudflared" -ForegroundColor Cyan
        exit 1
    }

    if (-not (Test-LocalPort -Port $port)) {
        Write-Host "[警告] 未检测到本机 127.0.0.1:$port 正在监听，请确认本地 gemini-web2api-go 已启动。" -ForegroundColor Yellow
    } else {
        Write-Host "[OK] 检测到本地服务 127.0.0.1:$port 正在运行。" -ForegroundColor Green
    }

    if ($token) {
        $publicHost = ($env:GEMINI_PUBLIC_HOSTNAME -replace '^https?://', '' -replace '/.*$', '').Trim()
        if ($publicHost) {
            Write-Host ""
            Write-Host "============================================================" -ForegroundColor Cyan
            Write-Host " Letterbook「设置 → 自定义 HTTPS 兼容接口」配置参考：" -ForegroundColor Cyan
            Write-Host "   接口基础地址 : https://$publicHost/v1" -ForegroundColor Green
            Write-Host "   API Key      : 与本地 gemini-web2api-go 配置保持一致" -ForegroundColor Green
            Write-Host "============================================================" -ForegroundColor Cyan
            Write-Host ""
        }
        Write-Host "正在使用 Cloudflare Named Tunnel (Token 模式) 启动固定隧道... (按 Ctrl+C 停止)" -ForegroundColor Cyan
        & $cloudflared tunnel --no-autoupdate run --token $token
        exit $LASTEXITCODE
    }

    $argsList = @("tunnel", "--no-autoupdate")
    if ($tunnelConfig) {
        $argsList += @("--config", $tunnelConfig)
    }
    $argsList += @("run", $tunnelName)
    Write-Host "正在使用 Cloudflare Named Tunnel (配置文件模式: $tunnelName) 启动固定隧道... (按 Ctrl+C 停止)" -ForegroundColor Cyan
    & $cloudflared @argsList
    exit $LASTEXITCODE
}

# Quick Tunnel 默认使用 Docker 常驻容器模式
$dockerCmd = Get-Command docker -ErrorAction SilentlyContinue
if (-not $dockerCmd) {
    Write-Host "[错误] 未检测到 docker 命令，请先安装并启动 Docker Desktop。" -ForegroundColor Red
    exit 1
}

$prev = $ErrorActionPreference
$ErrorActionPreference = "Continue"
& docker info 2>&1 | Out-Null
$dockerOk = ($LASTEXITCODE -eq 0)
$ErrorActionPreference = $prev
if (-not $dockerOk) {
    Write-Host "[错误] Docker Desktop 未运行，请先启动 Docker Desktop 后重试。" -ForegroundColor Red
    exit 1
}

if (-not $Restart) {
    $prev = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    $runningState = (& docker inspect -f "{{.State.Running}}" $tunnelContainer 2>$null)
    $inspectOk = ($LASTEXITCODE -eq 0)
    $ErrorActionPreference = $prev
    if ($inspectOk -and "$runningState".Trim() -eq "true") {
        $existingUrl = Get-DockerQuickTunnelUrl -ContainerName $tunnelContainer
        if ($existingUrl) {
            Write-Host "[OK] 检测到常驻隧道容器 $tunnelContainer 正在运行，直接复用当前公网地址（如需重建请加 -Restart）。" -ForegroundColor Green
            Show-QuickTunnelBanner -TunnelUrl $existingUrl -ContainerName $tunnelContainer
            exit 0
        }
        Write-Host "[提示] 容器 $tunnelContainer 正在运行但尚未提取到公网地址，正在等待日志输出..." -ForegroundColor Yellow
        for ($i = 0; $i -lt 20; $i++) {
            Start-Sleep -Seconds 1
            $existingUrl = Get-DockerQuickTunnelUrl -ContainerName $tunnelContainer
            if ($existingUrl) {
                Show-QuickTunnelBanner -TunnelUrl $existingUrl -ContainerName $tunnelContainer
                exit 0
            }
        }
        Write-Host "[警告] 未能从现有容器日志读取地址，将重建容器 $tunnelContainer。" -ForegroundColor Yellow
    }
}

# 自动检测 gemini-web2api 容器所在 Docker 网络；若未运行则回退到 host.docker.internal
$targetNetwork = $null
$prev = $ErrorActionPreference
$ErrorActionPreference = "Continue"
$targetRunning = (& docker inspect -f "{{.State.Running}}" $targetContainer 2>$null)
if ($LASTEXITCODE -eq 0 -and "$targetRunning".Trim() -eq "true") {
    $netRaw = (& docker inspect -f '{{range $k, $v := .NetworkSettings.Networks}}{{println $k}}{{end}}' $targetContainer 2>$null)
    if ($LASTEXITCODE -eq 0 -and $netRaw) {
        $firstNet = ($netRaw -split "`r?`n" | Where-Object { $_.Trim() } | Select-Object -First 1)
        if ($firstNet) {
            $targetNetwork = $firstNet.Trim()
        }
    }
}
$ErrorActionPreference = $prev

if ($targetNetwork) {
    $upstreamUrl = "http://${targetContainer}:${port}"
    Write-Host "[OK] 检测到容器 $targetContainer 运行在 Docker 网络 $targetNetwork，将直连 $upstreamUrl。" -ForegroundColor Green
} else {
    $upstreamUrl = "http://host.docker.internal:${port}"
    if (-not (Test-LocalPort -Port $port)) {
        Write-Host "[警告] 未检测到容器 $targetContainer 或本机 127.0.0.1:$port 监听，请确认 gemini-web2api-go 已启动。" -ForegroundColor Yellow
    } else {
        Write-Host "[OK] 检测到本机 127.0.0.1:$port 正在运行，容器将通过 $upstreamUrl 访问。" -ForegroundColor Green
    }
}

$prev = $ErrorActionPreference
$ErrorActionPreference = "Continue"
& docker rm -f $tunnelContainer 2>&1 | Out-Null
$ErrorActionPreference = $prev

$dockerArgs = @(
    "run", "-d",
    "--name", $tunnelContainer,
    "--restart", "unless-stopped"
)
if ($targetNetwork) {
    $dockerArgs += @("--network", $targetNetwork)
} else {
    $dockerArgs += @("--add-host", "host.docker.internal:host-gateway")
}
$dockerArgs += @(
    $tunnelImage,
    "tunnel", "--no-autoupdate", "--url", $upstreamUrl
)

Write-Host ""
Write-Host "正在以 Docker 常驻模式启动 Cloudflare Quick Tunnel ($tunnelContainer -> $upstreamUrl)..." -ForegroundColor Cyan

$prev = $ErrorActionPreference
$ErrorActionPreference = "Continue"
$runOut = & docker @dockerArgs 2>&1
$runCode = $LASTEXITCODE
$ErrorActionPreference = $prev

if ($runCode -ne 0) {
    Write-Host "[错误] 启动容器 $tunnelContainer 失败：" -ForegroundColor Red
    $runOut | ForEach-Object { Write-Host "$_" -ForegroundColor Red }
    exit $runCode
}

Write-Host "等待 Cloudflare 分配公网 HTTPS 地址（*.trycloudflare.com）..." -ForegroundColor Yellow

$tunnelUrl = $null
for ($i = 0; $i -lt 30; $i++) {
    Start-Sleep -Seconds 1
    $tunnelUrl = Get-DockerQuickTunnelUrl -ContainerName $tunnelContainer
    if ($tunnelUrl) {
        break
    }
    $prev = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    $stillRunning = (& docker inspect -f "{{.State.Running}}" $tunnelContainer 2>$null)
    $ErrorActionPreference = $prev
    if ("$stillRunning".Trim() -ne "true") {
        Write-Host "[错误] 容器 $tunnelContainer 已异常退出，最近日志如下：" -ForegroundColor Red
        $prev = $ErrorActionPreference
        $ErrorActionPreference = "Continue"
        & docker logs --tail 30 $tunnelContainer 2>&1 | ForEach-Object { Write-Host "$_" }
        $ErrorActionPreference = $prev
        exit 1
    }
}

if (-not $tunnelUrl) {
    Write-Host "[警告] 30 秒内未从容器日志中检测到 trycloudflare.com 地址，可稍后运行以下命令查看：" -ForegroundColor Yellow
    Write-Host "  docker logs $tunnelContainer" -ForegroundColor Cyan
    exit 1
}

Show-QuickTunnelBanner -TunnelUrl $tunnelUrl -ContainerName $tunnelContainer
exit 0
