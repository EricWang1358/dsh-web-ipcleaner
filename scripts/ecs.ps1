<#
.SYNOPSIS
  Measure the ECS subnet an authoritative DNS sees, plus the real egress, and judge consistency.
.DESCRIPTION
  Read-only. Queries whoami.ds.akahelp.net (TXT) for ns/ip/ecs, resolves the ECS
  network's owning country via ipinfo, and compares it with the web egress country.
.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File scripts/ecs.ps1
#>
[CmdletBinding()]
param(
    [int]$Retries = 3
)

$ErrorActionPreference = 'Continue'

function Get-Akahelp {
    for ($i = 1; $i -le $Retries; $i++) {
        $rec = Resolve-DnsName -Name 'whoami.ds.akahelp.net' -Type TXT -ErrorAction SilentlyContinue
        if ($rec) { return $rec }
        Start-Sleep -Seconds 1
    }
    return $null
}

function Get-Country([string]$Ip) {
    if (-not $Ip) { return $null }
    $json = & curl.exe -s --max-time 10 ('https://ipinfo.io/' + $Ip + '/json') 2>$null
    if (-not $json) { return $null }
    try { return ($json | ConvertFrom-Json).country } catch { return $null }
}

$pairs = @{}
$rec = Get-Akahelp
if ($rec) {
    foreach ($r in $rec) {
        if ($r.Strings -and $r.Strings.Count -ge 2) {
            $pairs[[string]$r.Strings[0]] = [string]$r.Strings[1]
        }
    }
}

$ecsRaw = $pairs['ecs']
$ecsNet = $null
if ($ecsRaw) {
    # format seen in the wild: "50.7.252.0/24/24" or "50.7.252.0/24"
    $parts = $ecsRaw.Split('/')
    if ($parts.Count -ge 2) { $ecsNet = $parts[0] + '/' + $parts[1] }
}

$exitJson = & curl.exe -s --max-time 12 https://ipinfo.io/json 2>$null
$exitIp = $null
$exitCountry = $null
$exitCity = $null
if ($exitJson) {
    try {
        $e = $exitJson | ConvertFrom-Json
        $exitIp = $e.ip; $exitCountry = $e.country; $exitCity = $e.city
    } catch { }
}

$ecsIp = $null
if ($ecsNet) { $ecsIp = $ecsNet.Split('/')[0] }
$ecsCountry = Get-Country $ecsIp

Write-Host ''
Write-Host '== measurements =='
Write-Host ('  resolver ns     : ' + $pairs['ns'])
Write-Host ('  resolver sees ip: ' + $pairs['ip'])
Write-Host ('  authority got   : ' + $ecsRaw)
Write-Host ('  ecs network     : ' + $ecsNet)
Write-Host ('  ecs country     : ' + $ecsCountry)
Write-Host ('  web egress      : ' + $exitIp + '  ' + $exitCity + '  ' + $exitCountry)

Write-Host ''
Write-Host '== verdict =='
if (-not $pairs['ecs'] -and -not $rec) {
    Write-Host '  FAIL  no answer from whoami.ds.akahelp.net (DNS path broken or blocked)'
    exit 2
}
if (-not $ecsNet) {
    Write-Host '  OK    resolver does not forward ECS at all (nothing to leak)'
    exit 0
}
if (-not $exitCountry) {
    Write-Host '  WARN  cannot determine egress country; inspect manually'
    exit 1
}
if ($ecsCountry -and $ecsCountry -eq $exitCountry) {
    Write-Host ('  PASS  ECS country (' + $ecsCountry + ') matches egress country')
    if ($exitIp -and $ecsNet) {
        $a = $exitIp.Split('.')
        $b = $ecsIp.Split('.')
        if ($a[0] -eq $b[0] -and $a[1] -eq $b[1] -and $a[2] -eq $b[2]) {
            Write-Host '        same /24 as the exit address'
        } else {
            Write-Host '        different /24 block, same country'
        }
    }
    exit 0
}
Write-Host ('  FAIL  ECS country (' + $ecsCountry + ') != egress country (' + $exitCountry + ')')
Write-Host '        -> DNS queries are leaving outside the tunnel, or DoH dialed IPv6.'
Write-Host '        -> See SKILL.md section 4 (main recipe) and references/mihomo-dns-internals.md (IPv6 trap).'
exit 1
