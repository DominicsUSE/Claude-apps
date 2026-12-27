; Built with Inno Setup 6: ISCC /DVersion=0.9.1 installer\nearglass.iss
#ifndef Version
  #error Pass the version with /DVersion=
#endif

[Setup]
AppId={{6E0B7C1E-3F0C-4B53-9D53-6B3B0F0A7C52}
AppName=Nearglass
AppVersion={#Version}
AppVerName=Nearglass {#Version}
VersionInfoVersion={#Version}
DefaultDirName={autopf}\Nearglass
DisableProgramGroupPage=yes
DisableWelcomePage=no
; For Program Files and for the firewall rule. The app itself never runs with these rights.
PrivilegesRequired=admin
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0.17763
SetupIconFile=..\crates\app\assets\nearglass.ico
UninstallDisplayIcon={app}\nearglass.exe
UninstallDisplayName=Nearglass
WizardStyle=modern
Compression=lzma2
SolidCompression=yes
OutputDir=..\target\installer
OutputBaseFilename=Nearglass-Setup-{#Version}
; Removing the app also removes its per-user data, which Inno Setup warns about.
UsedUserAreasWarning=no

[Messages]
WelcomeLabel2=This installs [name/ver] on your computer.%n%nWindows asks for an administrator's permission once. It is needed to install into Program Files and to let iPhones on your private networks reach Nearglass through Windows Firewall.%n%nNearglass itself runs without these rights.

[Tasks]
Name: desktopicon; Description: "Create a &desktop shortcut"

[Files]
Source: "..\target\release\nearglass.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\THIRD-PARTY.txt"; DestDir: "{app}"; Flags: ignoreversion

[Icons]
Name: "{autoprograms}\Nearglass"; Filename: "{app}\nearglass.exe"
Name: "{autodesktop}\Nearglass"; Filename: "{app}\nearglass.exe"; Tasks: desktopicon

[Registry]
; Written by the app when "Open when Windows starts" is on.
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueName: "Nearglass"; ValueType: none; Flags: uninsdeletevalue dontcreatekey

[Run]
Filename: "{app}\nearglass.exe"; Parameters: "--allow-firewall"; StatusMsg: "Letting iPhones on private networks through Windows Firewall..."; Flags: runhidden
Filename: "{app}\nearglass.exe"; Description: "Open Nearglass"; Flags: postinstall nowait skipifsilent

[UninstallRun]
Filename: "{app}\nearglass.exe"; Parameters: "--quit"; Flags: runhidden; RunOnceId: "Quit"
Filename: "{app}\nearglass.exe"; Parameters: "--remove-firewall"; Flags: runhidden; RunOnceId: "Firewall"

[UninstallDelete]
Type: filesandordirs; Name: "{localappdata}\Nearglass"
