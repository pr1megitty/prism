; Inno Setup script for Prism. Builds one Setup.exe that installs and starts Prism, and adds
; Prism to "Apps & features" so it can be uninstalled normally.
; Build:  iscc /DMyAppVersion=0.6.0 installer\prism.iss   (or run scripts\build-installer.ps1)

#define MyAppName "Prism"
#ifndef MyAppVersion
  #define MyAppVersion "0.6.0"
#endif
#define MyAppPublisher "PR1ME"
#define MyAppExeName "prism.exe"
#define BuildDir "..\build\windows\x64\runner\Release"

[Setup]
AppId={{B7C2D0B1-6C3B-4B58-9E0B-5B1F3E2A7C11}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppPublisher={#MyAppPublisher}
; installs for the current user only, so no administrator prompt
PrivilegesRequired=lowest
DefaultDirName={autopf}\{#MyAppName}
DefaultGroupName={#MyAppName}
; one click: no pages to click through
DisableWelcomePage=yes
DisableDirPage=yes
DisableProgramGroupPage=yes
DisableReadyPage=yes
DisableFinishedPage=yes
OutputDir=..\dist
OutputBaseFilename=Prism-Setup-{#MyAppVersion}
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
UninstallDisplayIcon={app}\{#MyAppExeName}
ArchitecturesInstallIn64BitMode=x64
CloseApplications=yes
RestartApplications=no

[Files]
Source: "{#BuildDir}\*"; DestDir: "{app}"; Flags: recursesubdirs createallsubdirs ignoreversion

[Icons]
Name: "{autoprograms}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"

[Run]
; starts Prism as soon as the install finishes
Filename: "{app}\{#MyAppExeName}"; Flags: nowait skipifsilent
