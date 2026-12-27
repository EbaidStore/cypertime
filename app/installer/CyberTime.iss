; مثبّت CyberTime لويندوز — بيتبني أوتوماتيك على GitHub Actions
#ifndef SourceDir
  #define SourceDir "build\windows\x64\runner\Release"
#endif
#ifndef OutDir
  #define OutDir "."
#endif
#define MyAppName "CyberTime"
#define MyAppVersion "1.6.0"
#define MyAppExeName "CyberTime.exe"

[Setup]
AppId={{9C4E2A10-7B3D-4F2A-9E55-A1B2C3D4E5F6}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppPublisher=CyberTime
DefaultDirName={autopf}\CyberTime
DefaultGroupName=CyberTime
DisableProgramGroupPage=yes
OutputDir={#OutDir}
OutputBaseFilename=CyberTime-Setup
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64
ArchitecturesInstallIn64BitMode=x64
UninstallDisplayName={#MyAppName}
UninstallDisplayIcon={app}\{#MyAppExeName}

[Languages]
Name: "en"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "إنشاء اختصار على سطح المكتب"; GroupDescription: "اختصارات:"; Flags: checkedonce

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: recursesubdirs createallsubdirs ignoreversion

[Icons]
Name: "{group}\CyberTime"; Filename: "{app}\{#MyAppExeName}"
Name: "{group}\إلغاء تثبيت CyberTime"; Filename: "{uninstallexe}"
Name: "{commondesktop}\CyberTime"; Filename: "{app}\{#MyAppExeName}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#MyAppExeName}"; Description: "تشغيل CyberTime"; Flags: nowait postinstall skipifsilent
