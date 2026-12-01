<#
.SYNOPSIS
  Restore the newest timestamped backups and hot-reload.
.DESCRIPTION
  For every dns_config.yaml / clash-verge.yaml / clash-verge-check.yaml /
  config.yaml that has a .bak-* sibling, restore the newest one, then call
  reload.ps1. Safe to run repeatedly.
.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File scripts/rollback.ps1
.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File scripts/rollback.ps1 -DryRun
#>
[CmdletBinding()]
param(
    [string]$ConfigDir,
    [switch]$DryRun
)

$ErrorActionPreference = 'Stop'

function Get-ConfigDir([string]$Hint) {
    if ($Hint -and (Test-Path $Hint)) { return (Resolve-Path $Hint).Path }
    $cands = @(
        (Join-Path $env:APPDATA 'io.github.clash-neo'),
        (Join-Path $env:APPDATA 'io.github.clash-verge-rev'),
        (Join-Path $env:APPDATA 'mihomo-party')
    )
    foreach ($c in $cands) { if (Test-Path $c) { return $c } }
    return $null
}

$dir = Get-ConfigDir $ConfigDir
if (-not $dir) { Write-Host 'ERROR: config directory not found; pass -ConfigDir'; exit 2 }
Write-Host ('config dir: ' + $dir)

$restored = 0
foreach ($n in @('dns_config.yaml', 'clash-verge.yaml', 'clash-verge-check.yaml', 'config.yaml')) {
    $target = Join-Path $dir $n
    $baks = Get-ChildItem -LiteralPath $dir -File -Filter ($n + '.bak-*') | Sort-Object LastWriteTime -Descending
    if (-not $baks -or $baks.Count -eq 0) { continue }
    $newest = $baks[0]
    Write-Host ('  ' + $n + ' <- ' + $newest.Name)
    if (-not $DryRun) {
        Copy-Item -LiteralPath $newest.FullName -Destination $target -Force
    }
    $restored++
}

if ($restored -eq 0) { Write-Host 'ERROR: no backups found'; exit 2 }
if ($DryRun) { Write-Host 'dry-run only; nothing restored'; exit 0 }

Write-Host ('restored ' + $restored + ' file(s)')
$reload = Join-Path $PSScriptRoot 'reload.ps1'
if (Test-Path $reload) {
    Write-Host ''
    & powershell -NoProfile -ExecutionPolicy Bypass -File $reload -ConfigDir $dir
}
Write-Host ''
Write-Host 'now run scripts/verify.ps1'
