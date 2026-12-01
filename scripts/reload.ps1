<#
.SYNOPSIS
  Hot-reload the mihomo-family core after a config edit, without dropping the tunnel.
.DESCRIPTION
  Tries the named control pipe first (many clients leave external-controller
  empty but always open external-controller-pipe), then falls back to the HTTP
  controller. Sends PUT /configs?force=true with {"path":"<runtime config>"}.
  A 204 response means the core accepted the file and rebuilt its listeners.
.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File scripts/reload.ps1
.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File scripts/reload.ps1 -ConfigDir "$env:APPDATA\io.github.clash-neo"
#>
[CmdletBinding()]
param(
    [string]$ConfigDir,
    [string]$ConfigPath,
    [string]$PipeName,
    [string]$ControllerUrl,
    [string]$Secret
)

$ErrorActionPreference = 'Stop'
$crlf = [string][char]13 + [string][char]10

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

function Resolve-RuntimeConfig([string]$Dir, [string]$Explicit) {
    if ($Explicit -and (Test-Path $Explicit)) { return (Resolve-Path $Explicit).Path }
    foreach ($n in @('clash-verge.yaml', 'config.yaml')) {
        $p = Join-Path $Dir $n
        if (Test-Path $p) { return $p }
    }
    return $null
}

function Send-PipeRequest([string]$Name, [string]$Method, [string]$Target, [string]$Body) {
    $pipe = New-Object System.IO.Pipes.NamedPipeClientStream('.', $Name, [System.IO.Pipes.PipeDirection]::InOut)
    try {
        $pipe.Connect(2000)
    }
    catch {
        $pipe.Dispose()
        throw ('pipe not available: ' + $Name)
    }
    $bodyBytes = [System.Text.Encoding]::UTF8.GetBytes($Body)
    $head = $Method + ' ' + $Target + ' HTTP/1.1' + $crlf
    $head += 'Host: localhost' + $crlf
    $head += 'Content-Type: application/json' + $crlf
    $head += 'Content-Length: ' + $bodyBytes.Length + $crlf
    $head += 'Connection: close' + $crlf + $crlf
    $raw = [System.Text.Encoding]::UTF8.GetBytes($head + $Body)
    $pipe.Write($raw, 0, $raw.Length)
    $pipe.Flush()

    $buf = New-Object byte[] 8192
    $sb = New-Object System.Text.StringBuilder
    try {
        $n = $pipe.Read($buf, 0, $buf.Length)
        while ($n -gt 0) {
            [void]$sb.Append([System.Text.Encoding]::UTF8.GetString($buf, 0, $n))
            $n = $pipe.Read($buf, 0, $buf.Length)
        }
    }
    catch { }
    $pipe.Dispose()
    return $sb.ToString()
}

$dir = Get-ConfigDir $ConfigDir
if (-not $dir) { Write-Host 'ERROR: config directory not found; pass -ConfigDir'; exit 2 }

$cfg = Resolve-RuntimeConfig $dir $ConfigPath
if (-not $cfg) { Write-Host 'ERROR: runtime config not found (clash-verge.yaml / config.yaml)'; exit 2 }

Write-Host ('config dir : ' + $dir)
Write-Host ('runtime    : ' + $cfg)

$body = @{ path = $cfg } | ConvertTo-Json -Compress

if ($PipeName) { $pipes = @($PipeName) }
else { $pipes = @('clash-neo-mihomo', 'clash-verge-mihomo', 'mihomo-party', 'clash-verge-service') }

foreach ($p in $pipes) {
    Write-Host ('trying pipe: ' + $p)
    try {
        $resp = Send-PipeRequest $p 'PUT' '/configs?force=true' $body
        if ($resp -match 'HTTP/1\.1 204') {
            Write-Host 'reload OK (204 via pipe)'
            exit 0
        }
        Write-Host ('pipe responded: ' + ($resp -split $crlf)[0])
        exit 1
    }
    catch {
        Write-Host ('  ' + $_.Exception.Message)
    }
}

if (-not $ControllerUrl) { $ControllerUrl = 'http://127.0.0.1:9097' }
Write-Host ('trying HTTP controller: ' + $ControllerUrl)
$headers = @{ 'Content-Type' = 'application/json' }
if ($Secret) { $headers['Authorization'] = 'Bearer ' + $Secret }
try {
    $r = Invoke-WebRequest -Uri ($ControllerUrl + '/configs?force=true') -Method Put -Body $body -Headers $headers -TimeoutSec 15 -UseBasicParsing
    if ($r.StatusCode -eq 204 -or $r.StatusCode -eq 200) {
        Write-Host ('reload OK (' + $r.StatusCode + ' via HTTP)')
        exit 0
    }
    Write-Host ('unexpected status: ' + $r.StatusCode)
    exit 1
}
catch {
    Write-Host ('HTTP reload failed: ' + $_.Exception.Message)
    Write-Host ''
    Write-Host 'No control endpoint reachable. Options:'
    Write-Host '  1) pass -PipeName / -ControllerUrl'
    Write-Host '  2) restart the client from its tray menu (brief network drop)'
    exit 2
}
