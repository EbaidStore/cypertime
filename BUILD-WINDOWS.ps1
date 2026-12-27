$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot
if (-not (Get-Command dotnet -ErrorAction SilentlyContinue)) { throw "Install .NET 10 SDK (x64)." }
if (-not (Get-Command flutter -ErrorAction SilentlyContinue)) { throw "Install Flutter 3.50.4 and add flutter/bin to PATH (Visual Studio Desktop C++ required)." }
function Run-Dotnet {
    & dotnet @args
    if ($LASTEXITCODE -ne 0) { throw "dotnet exit code $LASTEXITCODE" }
}
function Run-Flutter {
    & flutter @args
    if ($LASTEXITCODE -ne 0) { throw "Flutter exit code $LASTEXITCODE" }
}
Run-Dotnet --info
Run-Dotnet run --project tests/server/ServerChecks.csproj -c Release
$stage = Join-Path $PSScriptRoot 'stage'
New-Item -ItemType Directory -Force $stage | Out-Null
Copy-Item -Path (Join-Path $PSScriptRoot 'release/payloads') -Destination (Join-Path $stage 'payloads') -Recurse -Force
Copy-Item -Path (Join-Path $PSScriptRoot 'scripts') -Destination (Join-Path $stage 'scripts') -Recurse -Force
Copy-Item -Path (Join-Path $PSScriptRoot 'scripts/cybertime-setup.iss') -Destination (Join-Path $stage 'cybertime-setup.iss') -Force
Push-Location app
try {
    Run-Flutter pub get
    Run-Flutter test test/live_session_test.dart test/session_flow_test.dart test/sync_controller_test.dart test/offline_queue_test.dart
    Run-Flutter build web --release --no-web-resources-cdn
    $web = Join-Path $PSScriptRoot "server-source/wwwroot"
    New-Item -ItemType Directory -Force $web | Out-Null
    Copy-Item -Path "build/web/*" -Destination $web -Recurse -Force
    Run-Flutter build windows --release
    $dest = Join-Path $stage 'app-release'
    New-Item -ItemType Directory -Force $dest | Out-Null
    Copy-Item -Path 'build/windows/x64/runner/Release/*' -Destination $dest -Recurse -Force
} finally { Pop-Location }
Run-Dotnet publish server-source/CyberCafe.Api.csproj -c Release -r win-x64 --self-contained true -o (Join-Path $stage 'server')
Write-Host "Build finished: stage/app-release/CyberTime.exe and stage/server/CyberCafe.Api.exe."
Write-Host "Run BUILD-INSTALLER.bat if Inno Setup is installed, or use GitHub Actions to build installer and APK."
