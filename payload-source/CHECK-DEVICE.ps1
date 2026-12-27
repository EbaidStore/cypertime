param([string]$Ip,[int]$Port=34288,[switch]$TestNotification)
$ErrorActionPreference = 'Stop'
if (-not $Ip) { $Ip = Read-Host 'PS4 private IPv4 address' }
$Address = $null
if (-not [System.Net.IPAddress]::TryParse($Ip,[ref]$Address) -or $Address.AddressFamily -ne [System.Net.Sockets.AddressFamily]::InterNetwork) { throw 'A private IPv4 address is required.' }
$B=$Address.GetAddressBytes()
if (-not ($B[0] -eq 10 -or ($B[0] -eq 172 -and $B[1] -ge 16 -and $B[1] -le 31) -or ($B[0] -eq 192 -and $B[1] -eq 168))) { throw 'Only a private LAN device is allowed.' }
if ($Port -lt 1024 -or $Port -gt 65535) { throw 'Invalid port.' }
$url="http://$($Address.ToString()):$Port"
$health=Invoke-RestMethod -Uri "$url/api/health" -Method Get -TimeoutSec 5 -MaximumRedirection 0
if ($health.service -ne 'playtime-guard' -or $health.proto -ne 1) { throw 'The endpoint is not the CyberTime-compatible timer service.' }
$health | ConvertTo-Json -Depth 5
$secure=Read-Host 'Device token from your local lan.json (not logged)' -AsSecureString
$bstr=[Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
try {
  $token=[Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)
  $headers=@{ Authorization="Bearer $token" }
  $status=Invoke-RestMethod -Uri "$url/api/status" -Method Get -Headers $headers -TimeoutSec 5 -MaximumRedirection 0
  $status | ConvertTo-Json -Depth 8
  if ($TestNotification) {
    Invoke-RestMethod -Uri "$url/api/notification/test" -Method Post -Headers $headers -Body '{}' -ContentType 'application/json' -TimeoutSec 5 -MaximumRedirection 0 | ConvertTo-Json
    Write-Host 'Observe the console screen; an API acknowledgement is not visual proof.'
  }
} finally {
  [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
  Remove-Variable token,headers -ErrorAction SilentlyContinue
}
