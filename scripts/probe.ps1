<#
.SYNOPSIS
  Collect environment facts needed to diagnose DNS-path vs egress mismatches.
.DESCRIPTION
  Read-only. Prints adapters, per-interface DNS servers, default routes, proxy
  processes, listening control ports, the detected config directory, and the
  current dns: block of the runtime config.
.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File scripts/probe.ps1
#>
[CmdletBinding()]
param(
    [string]$ConfigDir
)

$ErrorActionPreference = 'SilentlyContinue'

function Write-Section([string]$Title) {
    Write-Host ''
    Write-Host ('== ' + $Title + ' ==')
}

function Get-ConfigDir([string]$Hint) {
    if ($Hint -and (Test-Path $Hint)) { return (Resolve-Path $Hint).Path }
    $cands = @(
        (Join-Path $env:APPDATA 'io.github.clash-neo'),
        (Join-Path $env:APPDATA 'io.github.clash-verge-rev'),
        (Join-Path $env:APPDATA 'mihomo-party')
    )
    foreach ($c in $cands) {
        if (Test-Path (Join-Path $c 'dns_config.yaml')) { return $c }
    }
    foreach ($c in $cands) {
        if (Test-Path (Join-Path $c 'clash-verge.yaml')) { return $c }
        if (Test-Path (Join-Path $c 'config.yaml')) { return $c }
    }
    return $null
}

function Show-DnsBlock([string]$Path) {
    if (-not (Test-Path $Path)) { return }
    $lines = Get-Content -LiteralPath $Path
    $start = -1
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -match '^dns:\s*$') { $start = $i; break }
    }
    if ($start -lt 0) { Write-Host '  (no dns: block)'; return }
    Write-Host ('  file: ' + $Path)
    for ($i = $start; $i -lt $lines.Count; $i++) {
        if ($i -gt $start -and $lines[$i] -match '^\S') { break }
        Write-Host ('  ' + $lines[$i])
    }
}

Write-Section 'OS / PowerShell'
Write-Host ('  ' + (Get-CimInstance Win32_OperatingSystem).Caption)
Write-Host ('  PowerShell ' + $PSVersionTable.PSVersion.ToString())
Write-Host ('  elevated: ' + ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator))

Write-Section 'Adapters (Up)'
Get-NetAdapter | Where-Object { $_.Status -eq 'Up' } |
    Format-Table -AutoSize Name, InterfaceDescription, LinkSpeed | Out-String -Width 200

Write-Section 'TUN-like adapters'
$tun = Get-NetAdapter | Where-Object { $_.InterfaceDescription -match 'Tunnel|Wintun|WireGuard|TAP' }
if ($tun) { $tun | Format-Table -AutoSize Name, InterfaceDescription, Status | Out-String -Width 200 }
else { Write-Host '  (none found)' }

Write-Section 'DNS servers per interface'
Get-DnsClientServerAddress -AddressFamily IPv4 |
    Where-Object { $_.ServerAddresses.Count -gt 0 } |
    Format-Table -AutoSize InterfaceAlias, ServerAddresses | Out-String -Width 200

Write-Section 'Default routes'
Get-NetRoute -DestinationPrefix '0.0.0.0/0' |
    Format-Table -AutoSize InterfaceAlias, NextHop, RouteMetric, InterfaceMetric | Out-String -Width 200

Write-Section 'Proxy / tunnel processes'
$procs = Get-Process | Where-Object { $_.ProcessName -match 'clash|mihomo|neo|verge|sing-box|v2ray|xray|hiddify' }
if ($procs) { $procs | Format-Table -AutoSize ProcessName, Id, Path | Out-String -Width 200 }
else { Write-Host '  (none found)' }

Write-Section 'Listening control / DNS ports'
Get-NetTCPConnection -State Listen |
    Where-Object { $_.LocalPort -in 53, 7890, 7891, 7892, 7893, 7897, 7898, 9090, 9097, 2080 } |
    Format-Table -AutoSize LocalAddress, LocalPort, OwningProcess | Out-String -Width 200

Write-Section 'Egress (web)'
$egress = & curl.exe -s --max-time 12 https://ipinfo.io/json 2>$null
if ($egress) { Write-Host ('  ' + $egress) } else { Write-Host '  (lookup failed)' }

Write-Section 'Config directory'
$dir = Get-ConfigDir $ConfigDir
if (-not $dir) {
    Write-Host '  (not detected; pass -ConfigDir)'
} else {
    Write-Host ('  ' + $dir)
    Get-ChildItem -LiteralPath $dir -File |
        Where-Object { $_.Name -match '^(dns_config|clash-verge|clash-verge-check|config)\.ya?ml$' } |
        ForEach-Object { Write-Host ('    ' + $_.Name + '  (' + $_.Length + ' bytes, ' + $_.LastWriteTime + ')') }
    Write-Section 'Current dns: block (runtime config)'
    $runtime = Join-Path $dir 'clash-verge.yaml'
    if (-not (Test-Path $runtime)) { $runtime = Join-Path $dir 'config.yaml' }
    Show-DnsBlock $runtime
}

Write-Section 'Next'
Write-Host '  Run scripts/ecs.ps1 to measure the ECS the authoritative DNS actually receives.'
