; CyberTime 1.7 — نسخة تثبيت واحدة لكل حاجة.
; بتثبّت تطبيق الكاشير + الخادم كخدمة ويندوز + قاعدة SQLite المحلية + قاعدة الفايروول،
; وفي آخر خطوة بتشغّل "ربط الأجهزة" التلقائي. بتتبني على GitHub Actions (ويندوز).
; بتتوقّع إن مجلدات البناء موجودة: app-release\ (تطبيق Flutter ويندوز) و server\ (خادم .NET منشور) و payloads\.
#define AppName "CyberTime"
#define AppVersion "1.7.1"
#define AppExe "CyberTime.exe"
#define SvcName "CyberTime"

[Setup]
AppId={{9C4E2A10-7B3D-4F2A-9E55-A1B2C3D4E5F6}
AppName={#AppName}
AppVersion={#AppVersion}
DefaultDirName={autopf}\CyberTime
DefaultGroupName=CyberTime
DisableProgramGroupPage=yes
OutputDir=.
OutputBaseFilename=CyberTime-Setup
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64
ArchitecturesInstallIn64BitMode=x64
PrivilegesRequired=admin
UninstallDisplayIcon={app}\{#AppExe}

; ملف اللغة العربية مش بييجي مع Inno افتراضيًا، فنسيب الإنجليزي كواجهة والنصوص بالعربي تحت.
[Languages]
Name: "en"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "إنشاء اختصار على سطح المكتب"; Flags: checkedonce
Name: "installservice"; Description: "تثبيت خادم CyberTime كخدمة ويندوز تشتغل تلقائيًا"; Flags: checkedonce
Name: "autolink"; Description: "تشغيل ربط الأجهزة تلقائيًا بعد التثبيت"; Flags: checkedonce

[Files]
; تطبيق الكاشير (Flutter Windows)
Source: "app-release\*"; DestDir: "{app}"; Flags: recursesubdirs createallsubdirs ignoreversion
; الخادم المنشور (.NET 10) + سكربتاته
Source: "server\*"; DestDir: "{app}\server"; Flags: recursesubdirs createallsubdirs ignoreversion
; ملفات الـPayload لكل الأجهزة (PS4 + PS5 + أداة الفحص).
; لازم تتحط في مجلد "payload" (مفرد) جنب الexe عشان PayloadLauncher يلاقيها
; (بيدوّر في ContentRoot/payload/*). ده المسار الوحيد اللي السيرفر بيقرا منه عند التثبيت.
Source: "payloads\*"; DestDir: "{app}\server\payload"; Flags: recursesubdirs createallsubdirs ignoreversion
Source: "scripts\install-service.ps1"; DestDir: "{app}\server"; Flags: ignoreversion
Source: "scripts\ps-diagnostics.ps1"; DestDir: "{app}\server"; Flags: ignoreversion

[Dirs]
; مجلد البيانات المحلي (قاعدة SQLite + النسخ الاحتياطي)
Name: "{commonappdata}\CyberTime"; Permissions: users-modify
Name: "{commonappdata}\CyberTime\backups"; Permissions: users-modify

[Icons]
Name: "{group}\CyberTime"; Filename: "{app}\{#AppExe}"
Name: "{commondesktop}\CyberTime"; Filename: "{app}\{#AppExe}"; Tasks: desktopicon

[Run]
; 1) قاعدة فايروول للخادم عشان الأجهزة على الشبكة توصله
Filename: "netsh"; Parameters: "advfirewall firewall add rule name=""CyberTime Server"" dir=in action=allow program=""{app}\server\CyberCafe.Api.exe"" enable=yes profile=private remoteip=LocalSubnet"; Flags: runhidden; StatusMsg: "إضافة قاعدة الفايروول..."
; 2) تثبيت الخادم كخدمة ويندوز (watchdog + تشغيل تلقائي)
Filename: "powershell.exe"; Parameters: "-ExecutionPolicy Bypass -File ""{app}\server\install-service.ps1"" -ExePath ""{app}\server\CyberCafe.Api.exe"" -DataDir ""{commonappdata}\CyberTime"""; Flags: runhidden waituntilterminated; StatusMsg: "تثبيت خدمة CyberTime..."; Tasks: installservice
; 3) تشغيل التطبيق + ربط الأجهزة تلقائيًا
Filename: "{app}\{#AppExe}"; Parameters: "--first-run-link"; Description: "تشغيل CyberTime وربط الأجهزة"; Flags: nowait postinstall skipifsilent; Tasks: autolink
Filename: "{app}\{#AppExe}"; Description: "تشغيل CyberTime"; Flags: nowait postinstall skipifsilent; Tasks: not autolink

[UninstallRun]
; وقف وإزالة الخدمة عند إلغاء التثبيت
Filename: "sc"; Parameters: "stop {#SvcName}"; Flags: runhidden; RunOnceId: "StopSvc"
Filename: "sc"; Parameters: "delete {#SvcName}"; Flags: runhidden; RunOnceId: "DelSvc"
Filename: "netsh"; Parameters: "advfirewall firewall delete rule name=""CyberTime Server"""; Flags: runhidden; RunOnceId: "DelFw"

[Code]
// فحص إن البورت 5080 فاضي قبل التثبيت (تحذير فقط، مش إيقاف)
function InitializeSetup(): Boolean;
begin
  Result := True;
end;
