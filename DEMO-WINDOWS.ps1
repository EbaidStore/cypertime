$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot
$serverExe = Join-Path $PSScriptRoot 'release\server\CyberCafe.Api.exe'
$cashierExe = Join-Path $PSScriptRoot 'release\cashier\CyberCafeCashier.exe'
if (!(Test-Path $serverExe) -or !(Test-Path $cashierExe)) { throw "Run BUILD-WINDOWS.bat first." }
if (Get-NetTCPConnection -LocalPort 5081 -State Listen -ErrorAction SilentlyContinue) { throw "Port 5081 is already in use. Close the old demo server first." }
$data = Join-Path $PSScriptRoot 'demo-data'
New-Item -ItemType Directory -Force $data | Out-Null
$env:CYBERCAFE_DEMO = '1'
$env:CYBERCAFE_DEMO_EMPTY = '1'
$env:CYBERTIME_CASHIER_DEMO = '1'
$env:CYBERCAFE_LOOPBACK = '1'
$env:CYBERCAFE_DB = Join-Path $data 'demo.db'
$env:CYBERCAFE_DATA_KEYS = Join-Path $data 'keys'
$env:CYBERCAFE_PORT = '5081'
# The separate test process inherits no external database configuration.
$env:ConnectionStrings__CyberCafe = ''
$proc = Start-Process -FilePath $serverExe -WorkingDirectory (Split-Path $serverExe) -PassThru
try {
    $ready = $false
    for ($i = 0; $i -lt 50; $i++) {
        if ($proc.HasExited) { throw "Server exited; inspect the server window." }
        try { $r = Invoke-WebRequest -Uri 'http://127.0.0.1:5081/' -UseBasicParsing -TimeoutSec 2; if ($r.StatusCode -eq 200) { $ready = $true; break } } catch {}
        Start-Sleep -Milliseconds 500
    }
    if (!$ready) { throw "Demo server not ready." }
    Write-Host 'Demo only: http://127.0.0.1:5081 | admin / 1234'
    Write-Host 'In cashier login, set server URL to http://127.0.0.1:5081'
    $client = Start-Process -FilePath $cashierExe -WorkingDirectory (Split-Path $cashierExe) -PassThru
    $client.WaitForExit()
} finally {
    if (!$proc.HasExited) { Stop-Process -Id $proc.Id; $proc.WaitForExit() }
}
