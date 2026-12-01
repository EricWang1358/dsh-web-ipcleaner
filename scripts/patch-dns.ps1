<#
.SYNOPSIS
  Rewrite the dns: block of a mihomo-family config so DNS follows the tunnel,
  while keeping proxy bootstrap and domestic routing intact.
.DESCRIPTION
  Edits only managed keys (respect-rules, nameserver, nameserver-policy,
  direct-nameserver, default-nameserver). Everything else in the block is kept
  byte-for-byte. Backs up each file with a timestamp, preserves the original
  line ending, and validates with PyYAML when available.

  Managed values:
    respect-rules      -> true
    nameserver         -> IPv4-literal DoH (avoids the IPv6 ECS trap)
    nameserver-policy  -> geosite:cn,private uses domestic DoH
    direct-nameserver  -> domestic resolvers
    default-nameserver -> IPs only (drops 'system' to avoid a TUN loop)
  Never touches proxy-server-nameserver; it is required for bootstrapping.
.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File scripts/patch-dns.ps1 -DryRun
.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File scripts/patch-dns.ps1
#>
[CmdletBinding()]
param(
    [string]$ConfigDir,
    [switch]$DryRun,
    [switch]$NoBackup,
    [string[]]$TargetFiles
)

$ErrorActionPreference = 'Stop'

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

function Get-TargetFiles([string]$Dir) {
    if ($TargetFiles -and $TargetFiles.Count -gt 0) { return $TargetFiles }
    $names = @('dns_config.yaml', 'clash-verge.yaml', 'clash-verge-check.yaml', 'config.yaml')
    $found = @()
    foreach ($n in $names) {
        $p = Join-Path $Dir $n
        if (-not (Test-Path $p)) { continue }
        $raw = Get-Content -LiteralPath $p -Raw
        if ($raw -match '(?m)^dns:\s*$') { $found += $p }
    }
    return $found
}

function Get-DnsRange([string[]]$Lines) {
    $start = -1
    for ($i = 0; $i -lt $Lines.Count; $i++) {
        if ($Lines[$i] -match '^dns:\s*$') { $start = $i; break }
    }
    if ($start -lt 0) { return @(-1, -1) }
    $end = $Lines.Count
    for ($i = $start + 1; $i -lt $Lines.Count; $i++) {
        if ($Lines[$i] -match '^\S') { $end = $i; break }
    }
    return @($start, $end)
}

function Parse-Entries([string[]]$Block) {
    $entries = New-Object System.Collections.ArrayList
    $cur = $null
    for ($i = 1; $i -lt $Block.Count; $i++) {
        $line = $Block[$i]
        if ($line -match '^  [A-Za-z_][A-Za-z0-9_-]*:') {
            if ($cur) { [void]$entries.Add($cur) }
            $cur = @{ Key = ($line.Trim().Split(':')[0]); Head = $line; Body = (New-Object System.Collections.ArrayList) }
        }
        elseif ($cur) {
            [void]$cur.Body.Add($line)
        }
    }
    if ($cur) { [void]$entries.Add($cur) }
    return $entries
}

function New-Entry([string]$Key, [string]$Head, $Body) {
    $a = New-Object System.Collections.ArrayList
    foreach ($b in $Body) { [void]$a.Add($b) }
    return @{ Key = $Key; Head = $Head; Body = $a }
}

function Get-CanonEntry([string]$Key) {
    switch ($Key) {
        'respect-rules'     { return (New-Entry 'respect-rules' '  respect-rules: true' @()) }
        'nameserver'        { return (New-Entry 'nameserver' '  nameserver:' @('  - https://1.1.1.1/dns-query', '  - https://1.0.0.1/dns-query')) }
        'nameserver-policy' { return (New-Entry 'nameserver-policy' '  nameserver-policy:' @("    'geosite:cn,private':", '      - https://doh.pub/dns-query', '      - https://dns.alidns.com/dns-query', '      - 223.5.5.5')) }
        'direct-nameserver' { return (New-Entry 'direct-nameserver' '  direct-nameserver:' @('  - 223.5.5.5', '  - 119.29.29.29', '  - https://doh.pub/dns-query')) }
    }
}

function Update-DnsBlock([string[]]$Lines) {
    $range = Get-DnsRange $Lines
    if ($range[0] -lt 0) { return $null }
    $start = $range[0]
    $end = $range[1]

    $block = @()
    for ($i = $start; $i -lt $end; $i++) { $block += $Lines[$i] }

    $entries = Parse-Entries $block

    foreach ($key in @('respect-rules', 'nameserver', 'nameserver-policy', 'direct-nameserver')) {
        $hit = $entries | Where-Object { $_.Key -eq $key } | Select-Object -First 1
        if ($hit) {
            $c = Get-CanonEntry $key
            $hit.Head = $c.Head
            $hit.Body = $c.Body
        }
        else {
            [void]$entries.Add((Get-CanonEntry $key))
            Write-Host ('    + added missing key: ' + $key)
        }
    }

    $dn = $entries | Where-Object { $_.Key -eq 'default-nameserver' } | Select-Object -First 1
    $kept = @()
    if ($dn) {
        foreach ($l in $dn.Body) {
            if ($l -match '^\s*-\s*system\s*$') { continue }
            $kept += $l
        }
    }
    if ($kept.Count -eq 0) { $kept = @('  - 223.6.6.6', '  - 119.29.29.29', '  - 8.8.8.8') }
    if ($dn) { $dn.Body = (New-Entry 'x' 'x' $kept).Body }
    else { [void]$entries.Add((New-Entry 'default-nameserver' '  default-nameserver:' $kept)) }

    $psn = $entries | Where-Object { $_.Key -eq 'proxy-server-nameserver' } | Select-Object -First 1
    if (-not $psn) {
        [void]$entries.Add((New-Entry 'proxy-server-nameserver' '  proxy-server-nameserver:' @('  - https://doh.pub/dns-query', '  - https://dns.alidns.com/dns-query', '  - tls://223.5.5.5')))
        Write-Host '    + added missing proxy-server-nameserver (domestic, required for bootstrap)'
    }

    $out = @('dns:')
    foreach ($e in $entries) {
        $out += $e.Head
        foreach ($b in $e.Body) { $out += $b }
    }

    $newLines = @()
    if ($start -gt 0) { $newLines += $Lines[0..($start - 1)] }
    $newLines += $out
    if ($end -lt $Lines.Count) { $newLines += $Lines[$end..($Lines.Count - 1)] }
    return $newLines
}

function Test-Yaml([string]$Path) {
    $py = Get-Command python -ErrorAction SilentlyContinue
    if (-not $py) { return @($true, 'python not found, skipped') }
    $code = "import yaml,sys; yaml.safe_load(open(sys.argv[1],encoding='utf-8'))"
    $raw = & python -c $code $Path 2>&1
    if ($LASTEXITCODE -eq 0) { return @($true, 'ok') }
    $msg = ($raw | Out-String).Trim()
    if ($msg -match 'No module named') { return @($true, 'PyYAML not installed, skipped') }
    return @($false, $msg)
}

$dir = Get-ConfigDir $ConfigDir
if (-not $dir) { Write-Host 'ERROR: config directory not found; pass -ConfigDir'; exit 2 }
Write-Host ('config dir: ' + $dir)

$targets = Get-TargetFiles $dir
if ($targets.Count -eq 0) { Write-Host 'ERROR: no file with a dns: block found'; exit 2 }

$ts = Get-Date -Format 'yyyyMMdd-HHmmss'
$lf = [string][char]10
$crlfSeq = [string][char]13 + [string][char]10
$anyChange = $false

foreach ($path in $targets) {
    Write-Host ''
    Write-Host ('--- ' + (Split-Path $path -Leaf))
    $rawText = [System.IO.File]::ReadAllText($path)
    $usesCrlf = $rawText.Contains($crlfSeq)
    $lines = @($rawText -split "\r?\n")
    if ($lines.Count -gt 0 -and $lines[$lines.Count - 1] -eq '') { $lines = $lines[0..($lines.Count - 2)] }

    $newLines = Update-DnsBlock $lines
    if (-not $newLines) { Write-Host '    (no dns: block, skipped)'; continue }

    $oldBlock = ($lines -join $lf)
    $newBlock = ($newLines -join $lf)
    if ($oldBlock -eq $newBlock) { Write-Host '    already compliant, no change'; continue }

    $anyChange = $true
    if ($DryRun) {
        Write-Host '    [dry-run] would become:'
        $r = Get-DnsRange $newLines
        for ($i = $r[0]; $i -lt $r[1]; $i++) { Write-Host ('      ' + $newLines[$i]) }
        continue
    }

    $bak = $path + '.bak-' + $ts
    if (-not $NoBackup) {
        Copy-Item -LiteralPath $path -Destination $bak -Force
        Write-Host ('    backup: ' + (Split-Path $bak -Leaf))
    }

    $nl = $lf
    if ($usesCrlf) { $nl = $crlfSeq }
    [System.IO.File]::WriteAllText($path, (($newLines -join $nl) + $nl), (New-Object System.Text.UTF8Encoding($false)))

    $check = Test-Yaml $path
    if ($check[0]) {
        Write-Host ('    yaml: ' + $check[1])
    }
    else {
        Write-Host ('    YAML INVALID: ' + $check[1])
        if (-not $NoBackup) { Copy-Item -LiteralPath $bak -Destination $path -Force; Write-Host '    restored from backup' }
        exit 3
    }
    Write-Host '    written'
}

Write-Host ''
if (-not $anyChange) { Write-Host 'nothing to do: target files already use the safe DNS shape' }
elseif ($DryRun) { Write-Host 'dry-run only; re-run without -DryRun, then scripts/reload.ps1' }
else { Write-Host 'applied; next: scripts/reload.ps1 then scripts/verify.ps1' }
