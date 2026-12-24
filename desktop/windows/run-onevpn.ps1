#Requires -Version 5.1
<#
.SYNOPSIS
    Launches the One VPN non-GPL desktop companion daemon and Liquid Glass console on Windows.
.DESCRIPTION
    Locates onevpn-core.exe, verifies strictly loopback proxy/control bindings, and starts
    the local HTTP CONNECT / SOCKS5 proxy (127.0.0.1:10808) and Control API / UI (127.0.0.1:10809).
#>
[CmdletBinding()]
param(
    [ValidateSet("off", "dns", "speed", "mask")]
    [string]$Mode = "speed",

    [string]$ProxyAddr = "127.0.0.1:10808",

    [string]$ControlAddr = "127.0.0.1:10809",

    [switch]$NoOpen,

    [string]$BinaryPath = ""
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

function Test-LoopbackBind {
    param([string]$Addr)
    return ($Addr -match '^(127\.0\.0\.1|localhost|\[::1\]):\d+$')
}

if (-not (Test-LoopbackBind $ProxyAddr)) {
    throw "Refusing non-loopback ProxyAddr '$ProxyAddr'. Use 127.0.0.1:<port>."
}
if (-not (Test-LoopbackBind $ControlAddr)) {
    throw "Refusing non-loopback ControlAddr '$ControlAddr'. Use 127.0.0.1:<port>."
}

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$candidates = @()
if ($BinaryPath) { $candidates += $BinaryPath }
$candidates += @(
    (Join-Path $scriptDir "onevpn-core.exe"),
    (Join-Path (Split-Path -Parent (Split-Path -Parent $scriptDir)) "core\go\onevpn-core.exe"),
    "onevpn-core.exe"
)

$resolved = $null
foreach ($candidate in $candidates) {
    if (Test-Path -LiteralPath $candidate -PathType Leaf) {
        $resolved = (Resolve-Path -LiteralPath $candidate).Path
        break
    }
    $cmd = Get-Command $candidate -ErrorAction SilentlyContinue
    if ($cmd) {
        $resolved = $cmd.Source
        break
    }
}

if (-not $resolved) {
    throw "onevpn-core.exe not found. Build it first with: cd core\go && go build -o ..\..\desktop\windows\onevpn-core.exe .\cmd\onevpn-core"
}

$uiDir = Join-Path (Split-Path -Parent $scriptDir) "ui"
$argsList = @(
    "--ui",
    "--mode", $Mode,
    "--proxy-addr", $ProxyAddr,
    "--control-addr", $ControlAddr
)
if (Test-Path -LiteralPath (Join-Path $uiDir "index.html") -PathType Leaf) {
    $argsList += @("--ui-dir", $uiDir)
}
if ($NoOpen) {
    $argsList += "--no-open"
}

Write-Host "Starting One VPN Core ($Mode) on http://$ControlAddr/ (proxy $ProxyAddr)..."
& $resolved @argsList
