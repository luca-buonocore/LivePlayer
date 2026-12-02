; LivePlayer installer for Windows (Inno Setup 6).
;
; Build the app first, then the installer:
;   flutter build windows --release
;   ISCC.exe windows\installer\liveplayer.iss
; The result is build\installer\LivePlayer-Setup-<version>.exe.
;
; It installs for the current user (no administrator rights needed), with a
; Start menu shortcut and an uninstaller in "Installed apps". The Visual C++
; runtime the app needs is copied next to it, so it starts on a PC that does
; not have it.

#define AppName "LivePlayer"
#define AppVersion "1.0.0"
#define AppExe "liveplayer.exe"
#define Release "..\..\build\windows\x64\runner\Release"
; The 64-bit runtime: the compiler is 32-bit, so System32 would be redirected
; to the 32-bit one; Sysnative is the real System32.
#define System "C:\Windows\Sysnative"

[Setup]
AppId={{E7A5E68F-96B8-4276-9CB2-2AF153BD829E}
AppName={#AppName}
AppVersion={#AppVersion}
AppPublisher=Luca
DefaultDirName={autopf}\{#AppName}
DefaultGroupName={#AppName}
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir=..\..\build\installer
OutputBaseFilename=LivePlayer-Setup-{#AppVersion}
SetupIconFile=..\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\{#AppExe}
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
CloseApplications=yes

[Languages]
Name: "italian"; MessagesFile: "compiler:Languages\Italian.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
Source: "{#Release}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "{#System}\msvcp140.dll"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#System}\vcruntime140.dll"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#System}\vcruntime140_1.dll"; DestDir: "{app}"; Flags: ignoreversion

[Icons]
Name: "{group}\{#AppName}"; Filename: "{app}\{#AppExe}"
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\{#AppExe}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#AppExe}"; Description: "{cm:LaunchProgram,{#AppName}}"; Flags: nowait postinstall skipifsilent
