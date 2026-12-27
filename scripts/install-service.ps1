# CyberTime local server — install as an auto-starting Windows Service that restarts on failure.
# Run in an elevated PowerShell:  powershell -ExecutionPolicy Bypass -File install-service.ps1 -ExePath "C:\CyberTime\CyberCafe.Api.exe"
param(
  [Parameter(Mandatory=$true)][string]$ExePath,
  [string]$ServiceName = "CyberTime",
  [int]$Port = 5080,
  [string]$DataDir = ""
)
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
sc.exe stop  $ServiceName 2>$null | Out-Null
sc.exe delete $ServiceName 2>$null | Out-Null
Start-Sleep -Seconds 1

# create the service, auto-start with Windows
sc.exe create $ServiceName binPath= "`"$ExePath`"" start= auto DisplayName= "CyberTime Local Server" | Out-Null
sc.exe description $ServiceName "CyberTime cyber-cafe local server (timers, device control, cloud relay)." | Out-Null

# WATCHDOG: on crash, restart after 5s; reset the fail counter daily. Three recovery actions.
sc.exe failure $ServiceName reset= 86400 actions= restart/5000/restart/5000/restart/10000 | Out-Null
sc.exe failureflag $ServiceName 1 | Out-Null

# port for the local server (read by the app via CYBERCAFE_PORT)
[Environment]::SetEnvironmentVariable("CYBERCAFE_PORT", "$Port", "Machine") | Out-Null

sc.exe start $ServiceName | Out-Null
Write-Host "CyberTime service installed (auto-start + auto-restart on failure) on port $Port."
