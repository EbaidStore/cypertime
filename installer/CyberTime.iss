; CyberTime Windows installer (Inno Setup 6). Build: run BUILD-INSTALLER.bat after BUILD-WINDOWS.bat.
; Installs the shop server as a Windows service that starts with the PC, opens the LAN port
; (private networks only), and adds a "CyberTime" desktop app that opens the cashier screen.
; Shop data lives in %ProgramData%\CyberTime and is never deleted by updates or uninstall.

#define AppName "CyberTime"
#define AppNameAr "سيبر تايم"
#ifndef AppVersion
  #define AppVersion "1.6.0"
#endif
#define Port "5080"
; Address of YOUR CyberTime cloud (the licensing server). Set it before building the installer:
;   ISCC /DCloudUrl=https://cloud.your-domain.com installer\CyberTime.iss
#ifndef CloudUrl
  #define CloudUrl ""
#endif

[Setup]
AppId={{6E1B7C42-4C55-4F3B-9B7E-2C3D1E7A9F10}
AppName={#AppNameAr}
AppVersion={#AppVersion}
AppPublisher=CyberTime
DefaultDirName={autopf}\CyberTime
DefaultGroupName={#AppNameAr}
DisableProgramGroupPage=yes
OutputDir=..\release\installer
OutputBaseFilename=CyberTime-Setup-{#AppVersion}
Compression=lzma2/max
SolidCompression=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0.17763
PrivilegesRequired=admin
WizardStyle=modern
SetupIconFile=cybertime.ico
UninstallDisplayIcon={app}\server\CyberCafe.Api.exe
CloseApplications=yes
; Sign the setup when a code-signing certificate is configured (removes the SmartScreen warning):
; SignTool=signtool sign /fd sha256 /tr http://timestamp.digicert.com /td sha256 /f "$qcert.pfx$q" /p "$qpass$q" $f

[Languages]
Name: "arabic"; MessagesFile: "compiler:Languages\Arabic.isl"
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "أيقونة على سطح المكتب"; GroupDescription: "اختصارات:"

[Files]
Source: "..\release\server\*"; DestDir: "{app}\server"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "..\release\payloads\playtime_guard.elf"; DestDir: "{app}\server\payload"; Flags: ignoreversion skipifsourcedoesntexist
Source: "..\release\payloads\cybertime_input.prx"; DestDir: "{app}\server\payload"; Flags: ignoreversion skipifsourcedoesntexist
Source: "..\release\payloads\playtime_guard_ps5.elf"; DestDir: "{app}\server\payload"; Flags: ignoreversion skipifsourcedoesntexist
Source: "open-cybertime.cmd"; DestDir: "{app}"; Flags: ignoreversion
; The cloud's PUBLIC license key (from https://<cloud>/api/license/public-key). Pinned so licenses cannot be faked.
Source: "license-public.pem"; DestDir: "{app}\server"; Flags: ignoreversion skipifsourcedoesntexist
#ifexist "..\app\build\windows\x64\runner\Release\CyberTime.exe"
  #define NativeApp
Source: "..\app\build\windows\x64\runner\Release\*"; DestDir: "{app}\desktop"; Flags: ignoreversion recursesubdirs createallsubdirs
#endif
Source: "cybertime.ico"; DestDir: "{app}"; Flags: ignoreversion

[Dirs]
Name: "{commonappdata}\CyberTime"; Permissions: system-full admins-full
Name: "{commonappdata}\CyberTime\backups"; Permissions: system-full admins-full

[Icons]
#ifdef NativeApp
; Native Flutter desktop app (CyberTime.exe) connects to the local service.
Name: "{group}\{#AppNameAr}"; Filename: "{app}\desktop\CyberTime.exe"
Name: "{autodesktop}\{#AppNameAr}"; Filename: "{app}\desktop\CyberTime.exe"; Tasks: desktopicon
#else
Name: "{group}\{#AppNameAr}"; Filename: "{app}\open-cybertime.cmd"; IconFilename: "{app}\cybertime.ico"; Flags: runminimized
Name: "{autodesktop}\{#AppNameAr}"; Filename: "{app}\open-cybertime.cmd"; IconFilename: "{app}\cybertime.ico"; Tasks: desktopicon; Flags: runminimized
#endif
Name: "{group}\بيانات المحل (نسخ احتياطي)"; Filename: "{commonappdata}\CyberTime"

[Run]
; Stop an older service before files are replaced is handled in [Code]; (re)create and start it here.
Filename: "{sys}\sc.exe"; Parameters: "create CyberTime binPath= ""\""{app}\server\CyberCafe.Api.exe\"""" start= delayed-auto DisplayName= ""CyberTime Shop Server"""; Flags: runhidden waituntilterminated; StatusMsg: "تجهيز خدمة السيرفر..."
Filename: "{sys}\sc.exe"; Parameters: "description CyberTime ""سيرفر سيبر تايم: الأجهزة والجلسات والفواتير"""; Flags: runhidden waituntilterminated
Filename: "{sys}\sc.exe"; Parameters: "failure CyberTime reset= 86400 actions= restart/5000/restart/5000/restart/30000"; Flags: runhidden waituntilterminated
Filename: "{sys}\netsh.exe"; Parameters: "advfirewall firewall delete rule name=""CyberTime Server"""; Flags: runhidden waituntilterminated
Filename: "{sys}\netsh.exe"; Parameters: "advfirewall firewall add rule name=""CyberTime Server"" dir=in action=allow protocol=TCP localport={#Port} profile=private"; Flags: runhidden waituntilterminated; StatusMsg: "فتح بورت الشبكة المحلية..."
Filename: "{sys}\sc.exe"; Parameters: "start CyberTime"; Flags: runhidden waituntilterminated; StatusMsg: "تشغيل السيرفر..."
Filename: "{app}\open-cybertime.cmd"; Description: "افتح سيبر تايم الآن"; Flags: postinstall nowait skipifsilent runminimized

[UninstallRun]
Filename: "{sys}\sc.exe"; Parameters: "stop CyberTime"; Flags: runhidden waituntilterminated; RunOnceId: "StopSvc"
Filename: "{sys}\sc.exe"; Parameters: "delete CyberTime"; Flags: runhidden waituntilterminated; RunOnceId: "DelSvc"
Filename: "{sys}\netsh.exe"; Parameters: "advfirewall firewall delete rule name=""CyberTime Server"""; Flags: runhidden waituntilterminated; RunOnceId: "DelFw"

[Code]
procedure StopOldService();
var Code: Integer;
begin
  Exec(ExpandConstant('{sys}\sc.exe'), 'stop CyberTime', '', SW_HIDE, ewWaitUntilTerminated, Code);
  Sleep(2500);
  Exec(ExpandConstant('{sys}\sc.exe'), 'delete CyberTime', '', SW_HIDE, ewWaitUntilTerminated, Code);
  Sleep(800);
end;

procedure WriteDefaultSettings();
var Path: String;
begin
  ForceDirectories(ExpandConstant('{commonappdata}\CyberTime'));
  Path := ExpandConstant('{commonappdata}\CyberTime\cybertime.env');
  if not FileExists(Path) then
    SaveStringToFile(Path,
      '# CyberTime server settings (KEY=VALUE). Restart the "CyberTime" service after editing.' + #13#10 +
      'CYBERCAFE_INSTALLED=1' + #13#10 +
      'CYBERCAFE_PORT={#Port}' + #13#10 +
      'CYBERTIME_CLOUD_URL={#CloudUrl}' + #13#10 +
      '# CYBERCAFE_CORS_ORIGINS=https://admin.example.com' + #13#10, False);
end;

procedure CurStepChanged(CurStep: TSetupStep);
begin
  // Settings must exist before the [Run] section starts the service.
  if CurStep = ssInstall then begin StopOldService(); WriteDefaultSettings(); end;
end;
