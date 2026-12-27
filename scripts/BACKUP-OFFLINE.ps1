param([Parameter(Mandatory=$true)][string]$DataDirectory, [Parameter(Mandatory=$true)][string]$Destination)
$ErrorActionPreference = 'Stop'
if (Get-Process -Name 'CyberCafe.Api' -ErrorAction SilentlyContinue) { throw 'Stop all CyberCafe.Api processes before taking an offline backup.' }
$src = (Resolve-Path $DataDirectory).Path
if (!(Get-ChildItem -LiteralPath $src -Filter '*.db' -File)) { throw 'No SQLite database found in the data directory.' }
if ((Get-ChildItem -LiteralPath $src -File | Where-Object { $_.Name -match '\.db-(wal|shm)$' })) { throw 'SQLite WAL/SHM still present. Shut down cleanly or take an online SQLite-native backup. Do not delete these files.' }
if (!(Test-Path $Destination)) { New-Item -ItemType Directory -Path $Destination | Out-Null }
$dest = (Resolve-Path $Destination).Path
if ($dest.StartsWith($src + [IO.Path]::DirectorySeparatorChar,[StringComparison]::OrdinalIgnoreCase) -or $dest -eq $src) { throw 'Choose a backup folder outside the data folder.' }
$archive = Join-Path $dest ("CyberTime-backup-" + (Get-Date -Format 'yyyyMMdd-HHmmss') + ".zip")
Compress-Archive -Path (Join-Path $src '*') -DestinationPath $archive -CompressionLevel Optimal
Get-FileHash -Algorithm SHA256 $archive
Write-Host "Copy to encrypted/off-device storage. Archive may contain customer records and encryption keys. Never publish it."
