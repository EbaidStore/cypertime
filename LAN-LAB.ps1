$ErrorActionPreference='Stop'
Set-Location $PSScriptRoot
$server=Join-Path $PSScriptRoot 'release\server\CyberCafe.Api.exe'
$cashier=Join-Path $PSScriptRoot 'release\cashier\CyberCafeCashier.exe'
if(!(Test-Path $server) -or !(Test-Path $cashier)){throw 'Run BUILD-WINDOWS.bat first.'}
Write-Host 'Use only on your trusted private shop LAN. No production data. No router port forwarding.'
Get-NetIPAddress -AddressFamily IPv4 | Where-Object {$_.IPAddress -match '^(10\.|192\.168\.|172\.(1[6-9]|2[0-9]|3[01])\.)'} | Select-Object InterfaceAlias,IPAddress | Format-Table
$ip=Read-Host 'Enter the private IPv4 of THIS PC on the same network as your console'
if($ip -notmatch '^(10\.|192\.168\.|172\.(1[6-9]|2[0-9]|3[01])\.)' -or !(Get-NetIPAddress -IPAddress $ip -AddressFamily IPv4 -ErrorAction SilentlyContinue)){throw 'Choose a listed private IPv4 address.'}
if(Get-NetTCPConnection -LocalPort 5082 -State Listen -ErrorAction SilentlyContinue){throw 'Port 5082 is already in use.'}
$secure=Read-Host 'Enter a new lab admin password (16+ characters)' -AsSecureString
$bstr=[Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
try{$password=[Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)}finally{[Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)}
if($password.Length -lt 16){throw 'Password too short.'}
$data=Join-Path $PSScriptRoot ('lan-lab-'+([Guid]::NewGuid().ToString('N').Substring(0,8)))
New-Item -ItemType Directory $data | Out-Null
$env:CYBERCAFE_LAN_LAB='1';$env:CYBERCAFE_LAN_IP=$ip;$env:CYBERCAFE_LAB_PASSWORD=$password
$env:CYBERCAFE_DEMO='1';$env:CYBERCAFE_DEMO_EMPTY='1';$env:CYBERCAFE_DB=Join-Path $data 'lab.db'
$env:CYBERCAFE_DATA_KEYS=Join-Path $data 'keys';$env:CYBERCAFE_PORT='5082';$env:CYBERTIME_LAB_URL="http://${ip}:5082";$env:ConnectionStrings__CyberCafe=''
$proc=Start-Process -FilePath $server -WorkingDirectory (Split-Path $server) -PassThru
Remove-Item Env:CYBERCAFE_LAB_PASSWORD;$password=$null
try {
 $ready=$false
 for($i=0;$i -lt 45;$i++){if($proc.HasExited){throw 'Server stopped. Check its window.'};try{if((Invoke-WebRequest -Uri "$env:CYBERTIME_LAB_URL/api/health" -UseBasicParsing -TimeoutSec 2).StatusCode -eq 200){$ready=$true;break}}catch{};Start-Sleep -Milliseconds 500}
 if(!$ready){throw 'Server not ready.'}
 Write-Host "Lab server: $env:CYBERTIME_LAB_URL | Username admin | use the password you just entered."
 Write-Host 'Allow the server only on a private Windows firewall profile if prompted. Do not expose to internet.'
 $client=Start-Process -FilePath $cashier -WorkingDirectory (Split-Path $cashier) -PassThru;$client.WaitForExit()
}finally{if(!$proc.HasExited){Stop-Process -Id $proc.Id;$proc.WaitForExit()}}
