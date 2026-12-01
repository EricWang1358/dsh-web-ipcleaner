<#
.SYNOPSIS
  Verify that DNS, egress and basic connectivity are all consistent after a patch.
.DESCRIPTION
  Checks TUN attachment and default route, runs the ECS measurement, then does
  three smoke requests (two domestic, one foreign). Returns non-zero if any check
  fails, so it can gate a scripted rollout.
.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File scripts/verify.ps1
#>
[CmdletBinding()]
param(
    [int]$TimeoutSec = 20
)

$ErrorActionPreference = 'Continue'
$fail = 0

function Write-Check([string]$Name, [bool]$Ok, [string]$Detail) {
    if ($Ok) { Write-Host ('  PASS  ' + $Name + '  ' + $Detail) }
    else { Write-Host ('  FAIL  ' + $Name + '  ' + $Detail); $script:fail++ }
}

Write-Host ''
Write-Host '== tunnel =='
$tun = Get-NetAdapter | Where-Object { $_.Status -eq 'Up' -and $_.InterfaceDescription -match 'Tunnel|Wintun|WireGuard' } | Select-Object -First 1
Write-Check 'tun adapter up' ([bool]$tun) $(if ($tun) { $tun.Name + ' / ' + $tun.InterfaceDescription } else { 'none' })

$def = Get-NetRoute -DestinationPrefix '0.0.0.0/0' | Sort-Object InterfaceMetric | Select-Object -First 1
$viaTun = $false
if ($tun -and $def) { $viaTun = ($def.InterfaceAlias -eq $tun.Name) }
Write-Check 'default route via tun' $viaTun $(if ($def) { $def.InterfaceAlias + ' -> ' + $def.NextHop } else { 'none' })

Write-Host ''
Write-Host '== dns path =='
$ecsScript = Join-Path $PSScriptRoot 'ecs.ps1'
if (Test-Path $ecsScript) {
    & powershell -NoProfile -ExecutionPolicy Bypass -File $ecsScript
    $ecsCode = $LASTEXITCODE
    if ($ecsCode -ne 0) { $script:fail++ }
}
else {
    Write-Host '  (scripts/ecs.ps1 not found)'
    $script:fail++
}

Write-Host ''
Write-Host '== connectivity =='
$targets = @(
    @{ Name = 'baidu';    Url = 'https://www.baidu.com';        Max = 3.0 },
    @{ Name = 'taobao';   Url = 'https://www.taobao.com';       Max = 4.0 },
    @{ Name = 'github';   Url = 'https://github.com';           Max = 10.0 }
)
foreach ($t in $targets) {
    $out = & curl.exe -s -o NUL -w '%{http_code} %{time_total}' --max-time $TimeoutSec $t.Url 2>$null
    $parts = "$out".Trim().Split(' ')
    $code = $parts[0]
    $secs = 0.0
    if ($parts.Count -gt 1) { [void][double]::TryParse($parts[1], [ref]$secs) }
    $ok = ($code -eq '200' -or $code -eq '204' -or $code -eq '301' -or $code -eq '302')
    if ($ok -and $secs -gt $t.Max) { $ok = $false; $detail = ('slow: ' + $secs + 's > ' + $t.Max + 's') }
    else { $detail = ('http ' + $code + ' in ' + $secs + 's') }
    Write-Check $t.Name $ok $detail
}

Write-Host ''
if ($fail -eq 0) { Write-Host 'RESULT: all checks passed'; exit 0 }
Write-Host ('RESULT: ' + $fail + ' check(s) failed; consider scripts/rollback.ps1')
exit 1
