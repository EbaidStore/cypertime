$ErrorActionPreference='Stop'
Set-Location (Join-Path $PSScriptRoot '..')
if (-not (Get-Command flutter -ErrorAction SilentlyContinue)) { throw 'Install Flutter SDK and Android SDK first. Run flutter doctor.' }
foreach ($project in @('shop-app-flutter','admin-flutter')) {
    Push-Location $project
    try {
        & flutter pub get; if ($LASTEXITCODE -ne 0) { throw 'pub get failed' }
        & flutter analyze; if ($LASTEXITCODE -ne 0) { throw 'analysis failed' }
        & flutter build apk --debug; if ($LASTEXITCODE -ne 0) { throw 'APK build failed' }
    } finally { Pop-Location }
}
