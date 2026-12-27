# Windows PowerShell 5.1 / PowerShell 7. Read-only checks for a local HTTP proxy.
[CmdletBinding()]
param(
    [ValidateRange(1, 65535)]
    [int]$Port
)

$ErrorActionPreference = 'Stop'
if (-not $PSBoundParameters.ContainsKey('Port')) {
    $settings = Get-ItemProperty -LiteralPath 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' -ErrorAction SilentlyContinue
    if ($settings.ProxyEnable -ne 1) {
        Write-Output 'No enabled Windows manual proxy. Use -Port with a trusted HTTP or mixed port.'
        exit 2
    }
    $entries = @{}
    foreach ($entry in ([string]$settings.ProxyServer -split ';')) {
        if ($entry.Trim() -match '^(?:(https|http)\s*=\s*)?(?:http://)?(?:127\.0\.0\.1|localhost):([0-9]{1,5})/?$') {
            $entries[[string]$Matches[1]] = [int]$Matches[2]
        }
    }
    if ($entries.ContainsKey('https')) { $Port = $entries['https'] }
    elseif ($entries.ContainsKey('')) { $Port = $entries[''] }
    elseif ($entries.ContainsKey('http')) { $Port = $entries['http'] }
    if ($Port -lt 1 -or $Port -gt 65535) {
        Write-Output 'No supported loopback proxy. Check your proxy app and specify -Port.'
        exit 2
    }
}

$client = [Net.Sockets.TcpClient]::new()
try {
    $connected = $client.ConnectAsync('127.0.0.1', $Port).Wait(3000) -and $client.Connected
} catch {
    $connected = $false
} finally {
    $client.Dispose()
}
if (-not $connected) {
    Write-Output "TCP $Port unavailable. Check the local proxy app."
    exit 3
}
Write-Output "TCP $Port OK"
$curl = Join-Path $env:SystemRoot 'System32\curl.exe'
if (-not (Test-Path -LiteralPath $curl -PathType Leaf)) {
    Write-Output 'Windows curl.exe is required for HTTPS checks.'
    exit 4
}
$proxy = "http://127.0.0.1:$Port"
$targets = [ordered]@{
    Codex = 'https://chatgpt.com/backend-api/codex/responses'
    API   = 'https://api.openai.com/v1/models'
}
$failed = $false
foreach ($target in $targets.Keys) {
    $result = & $curl -q --silent --proxy $proxy --noproxy 'localhost,127.0.0.1,::1' --connect-timeout 5 --max-time 12 --output NUL --write-out '%{http_connect} %{http_code} %{ssl_verify_result}' $targets[$target] 2>$null
    $code = $LASTEXITCODE
    if ($code -eq 0 -and $result -match '^200 ([1-5][0-9]{2}) 0$') {
        Write-Output "$target CONNECT=200 TLS=OK HTTP=$($Matches[1])"
    } else {
        Write-Output "$target connection check failed (curl exit=$code)."
        $failed = $true
    }
}
if ($failed) { exit 5 }
Write-Output 'Both endpoints returned HTTP responses. Sign-in and streaming remain untested.'
Write-Output 'Example settings for review (no files changed):'
Write-Output "HTTP_PROXY=$proxy"
Write-Output "HTTPS_PROXY=$proxy"
Write-Output 'NO_PROXY=localhost,127.0.0.1,::1'
