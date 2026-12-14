#ifdef STAGING
  #define AppName "SkillDeck Staging"
  #define AppExeName "SkillDeckStaging.exe"
#else
  #define AppName "SkillDeck"
  #define AppExeName "SkillDeck.exe"
#endif
#define AppPublisher "Feiyu Liu"

#ifndef AppVersion
  #define AppVersion "1.0.0.0"
#endif
#ifndef SourceDir
  #ifdef STAGING
    #define SourceDir SourcePath + "..\..\..\build\windows\x64\runner\staging\Release"
  #else
    #define SourceDir SourcePath + "..\..\..\build\windows\x64\runner\Release"
  #endif
#endif
#ifndef OutputDir
  #define OutputDir SourcePath + "..\..\..\dist\windows"
#endif

[Setup]
#ifdef STAGING
AppId={{96878DDB-3D74-4BBD-83E2-F80EDF4B4025}
#else
AppId={{4B88C1CF-8933-4C84-BDCE-1980AA1C73A4}
#endif
AppName={#AppName}
AppVersion={#AppVersion}
AppPublisher={#AppPublisher}
SetupIconFile={#SourcePath}..\..\runner\resources\app_icon.ico
#ifdef STAGING
DefaultDirName={localappdata}\Programs\SkillDeck Staging
#else
DefaultDirName={localappdata}\Programs\SkillDeck
#endif
DefaultGroupName={#AppName}
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir={#OutputDir}
#ifdef STAGING
OutputBaseFilename=skilldeck-staging-{#AppVersion}-windows-x64-setup
#else
OutputBaseFilename=skilldeck-{#AppVersion}-windows-x64-setup
#endif
Compression=lzma2
SolidCompression=yes
CloseApplications=force
RestartApplications=no
UninstallDisplayIcon={app}\{#AppExeName}
WizardStyle=modern
#ifndef STAGING
; Broadcast the PATH change so new terminals pick up the skilldeck CLI.
ChangesEnvironment=yes
#endif

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\{#AppName}"; Filename: "{app}\{#AppExeName}"
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\{#AppExeName}"; Tasks: desktopicon

[Tasks]
Name: "desktopicon"; Description: "Create a desktop shortcut"; GroupDescription: "Additional shortcuts:"; Flags: unchecked

#ifndef STAGING
[Registry]
; The App keeps the skilldeck CLI at %USERPROFILE%\.skilldeck\bin (ADR-0111).
; Add it to the user PATH once; no administrator rights are needed.
Root: HKCU; Subkey: "Environment"; ValueType: expandsz; ValueName: "Path"; ValueData: "{olddata};%USERPROFILE%\.skilldeck\bin"; Check: NeedsSkillDeckCliPath

#endif

[Run]
Filename: "{app}\{#AppExeName}"; Description: "Launch {#AppName}"; Flags: nowait postinstall

#ifndef STAGING
[Code]
function NeedsSkillDeckCliPath(): Boolean;
var
  Current: string;
begin
  if not RegQueryStringValue(HKCU, 'Environment', 'Path', Current) then
  begin
    Result := True;
    exit;
  end;
  { Match either the literal or the expanded form, case-insensitively. }
  Result :=
    (Pos(';' + Uppercase('%USERPROFILE%\.skilldeck\bin') + ';',
      ';' + Uppercase(Current) + ';') = 0) and
    (Pos(';' + Uppercase(ExpandConstant('{%USERPROFILE}') + '\.skilldeck\bin') + ';',
      ';' + Uppercase(Current) + ';') = 0);
end;
#endif
