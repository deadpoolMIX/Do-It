#ifndef AppVersion
  #define AppVersion "0.1.0"
#endif

[Setup]
AppId=DoItLocal.Todo
AppName=Do It
AppVersion={#AppVersion}
AppPublisher=Do It
AppMutex=Local\DoIt.Todo
DefaultDirName={localappdata}\Programs\Do It
DefaultGroupName=Do It
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir=..\output
OutputBaseFilename=DoIt-windows-x64-setup
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
SetupIconFile=..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\do_it.exe

[Files]
Source: "..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs; Excludes: "*.pdb,*.lib,*.exp"

[Icons]
Name: "{autoprograms}\Do It"; Filename: "{app}\do_it.exe"

[Run]
Filename: "{app}\do_it.exe"; Description: "Launch Do It"; Flags: nowait postinstall skipifsilent
