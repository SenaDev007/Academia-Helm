; ═══════════════════════════════════════════════════════════════════════════
; Academia Helm — Installateur Windows (Inno Setup 6)
; ⭐ 2026-12-13 — Version Windows installable
;
; Prérequis d'exécution :
;   1. `flutter build windows --release` a réussi (voir docs/BUILD_WINDOWS.md)
;   2. Inno Setup 6 installé (https://jrsoftware.org/isdl.php)
;   3. Compiler avec : iscc windows\installer.iss
;      → sortie : windows\installer\AcademiaHelm-Setup-<version>.exe
;
; NB : après un bump de version (pubspec.yaml), mettre à jour MyAppVersion
;      ci-dessous ET msix_version dans pubspec.yaml.
; ═══════════════════════════════════════════════════════════════════════════

#define MyAppName "Academia Helm"
#define MyAppVersion "1.0.57"
#define MyAppPublisher "Yehior Tech"
#define MyAppURL "https://academiahelm.com"
#define MyAppExeName "academia_helm.exe"

[Setup]
; GUID stable — NE PAS régénérer : il garantit les mises à jour en place
; (l'installateur remplace l'ancienne version sans dupliquer l'entrée
; « Applications installées » de Windows).
AppId={{C041380F-70C5-4AF2-968F-3A0A3DD78719}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppVerName={#MyAppName} {#MyAppVersion}
AppPublisher={#MyAppPublisher}
AppPublisherURL={#MyAppURL}
AppSupportURL={#MyAppURL}
DefaultDirName={autopf}\AcademiaHelm
DefaultGroupName={#MyAppName}
DisableProgramGroupPage=yes
; Icône Windows (résolutions 16→256 générées depuis le logo officiel)
SetupIconFile=..\assets\brand\app_icon.ico
UninstallDisplayName={#MyAppName}
UninstallDisplayIcon={app}\{#MyAppExeName}
OutputDir=installer
OutputBaseFilename=AcademiaHelm-Setup-{#MyAppVersion}
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
; Application 64 bits (Flutter Windows x64)
ArchitecturesInstallIn64BitMode=x64compatible
ArchitecturesAllowed=x64compatible
; Windows 10+ requis (WebView2 / DLL système du runner Flutter)
MinVersion=10.0
PrivilegesRequiredOverridesAllowed=dialog

[Languages]
Name: "french"; MessagesFile: "compiler:Languages\French.isl"
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; \
    GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked
Name: "quicklaunchicon"; Description: "{cm:CreateQuickLaunchIcon}"; \
    GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked; \
    OnlyBelowVersion: 6.1

[Files]
; Le build Flutter Release complet (exe + DLL + data\ + sqlite3.dll)
Source: "..\build\windows\x64\runner\Release\*"; \
    DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"
Name: "{group}\{cm:UninstallProgram,{#MyAppName}}"; Filename: "{uninstallexe}"
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; \
    Tasks: desktopicon
Name: "{userappdata}\Microsoft\Internet Explorer\Quick Launch\{#MyAppName}"; \
    Filename: "{app}\{#MyAppExeName}"; Tasks: quicklaunchicon

[Run]
Filename: "{app}\{#MyAppExeName}"; Description: "{cm:LaunchProgram,{#MyAppName}}"; \
    Flags: nowait postinstall skipifsilent

[UninstallDelete]
; Cache Google Fonts / logs éventuels laissés dans le dossier d'installation
Type: filesandordirs; Name: "{app}\data"
