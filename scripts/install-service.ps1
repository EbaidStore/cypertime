# CyberTime local server — install as an auto-starting Windows Service that restarts on failure.
# Run in an elevated PowerShell:  powershell -ExecutionPolicy Bypass -File install-service.ps1 -ExePath "C:\CyberTime\CyberCafe.Api.exe"
param(
  [Parameter(Mandatory=$true)][string]$ExePath,
  [string]$ServiceName = "CyberTime",
  [int]$Port = 5080,
  [string]$DataDir = ""
)
$ErrorActionPreference = "Stop"
if (-not (Test-Path $ExePath)) { Write-Error "ExePath not found: $ExePath"; exit 1 }
if ($DataDir -ne "") {
  if (-not (Test-Path $DataDir)) { New-Item -ItemType Directory -Force -Path $DataDir | Out-Null }
  # Keep the database, keys and backups OUTSIDE the install folder so an app update never
  # wipes shop data. The server reads these exact variables (see Program.cs): CYBERCAFE_HOME
  # is the data root, CYBERCAFE_INSTALLED=1 makes it put cybercafe.db + keys there, and we
  # point the DB explicitly too for safety.
  [Environment]::SetEnvironmentVariable("CYBERCAFE_HOME", "$DataDir", "Machine") | Out-Null
  [Environment]::SetEnvironmentVariable("CYBERCAFE_INSTALLED", "1", "Machine") | Out-Null
  [Environment]::SetEnvironmentVariable("CYBERCAFE_DB", (Join-Path $DataDir "cybercafe.db"), "Machine") | Out-Null
}

# stop/remove any previous instance
$existing = Get-Service -Name $ServiceName -ErrorAction SilentlyContinue
if ($null -ne $existing) {
  if ($existing.Status -ne "Stopped") {
    Stop-Service -Name $ServiceName -ErrorAction Stop
    $existing.WaitForStatus("Stopped", [TimeSpan]::FromSeconds(30))
  }
  sc.exe delete $ServiceName | Out-Null
  if ($LASTEXITCODE -ne 0) { throw "Unable to remove previous service" }
  $existing.Dispose()
  Start-Sleep -Seconds 2
}

# create the service, auto-start with Windows
sc.exe create $ServiceName binPath= "`"$ExePath`"" start= auto DisplayName= "CyberTime Local Server" | Out-Null
if ($LASTEXITCODE -ne 0) { throw "Unable to create CyberTime service" }
sc.exe description $ServiceName "CyberTime cyber-cafe local server (timers, device control, cloud relay)." | Out-Null

# WATCHDOG: on crash, restart after 5s; reset the fail counter daily. Three recovery actions.
sc.exe failure $ServiceName reset= 86400 actions= restart/5000/restart/5000/restart/10000 | Out-Null
sc.exe failureflag $ServiceName 1 | Out-Null

# port for the local server (read by the app via CYBERCAFE_PORT)
[Environment]::SetEnvironmentVariable("CYBERCAFE_PORT", "$Port", "Machine") | Out-Null

Start-Service -Name $ServiceName -ErrorAction Stop
$ready = $false
for ($i = 0; $i -lt 30; $i++) {
  try {
    $health = Invoke-RestMethod -Uri "http://127.0.0.1:$Port/api/health" -TimeoutSec 2
    if ($health.ok -eq $true -and $health.dbOk -eq $true -and $health.version -eq "1.8.1") { $ready = $true; break }
  } catch { }
  Start-Sleep -Seconds 1
}
if (-not $ready) { throw "CyberTime service started but API/database health check failed. Check service and server logs." }
Write-Host "CyberTime service installed (auto-start + auto-restart on failure) on port $Port."
