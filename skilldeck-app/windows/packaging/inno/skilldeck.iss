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
Name: "clipath"; Description: "Add the skilldeck command to PATH (recommended)"; GroupDescription: "Command line:"
#endif

[Run]
Filename: "{app}\{#AppExeName}"; Description: "Launch {#AppName}"; Flags: nowait postinstall

#ifndef STAGING
#define StoreScheme "skilldeck"
[Registry]
Root: HKCU; Subkey: "Software\Classes\{#StoreScheme}"; ValueType: string; ValueName: ""; ValueData: "URL:SkillDeck"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\{#StoreScheme}"; ValueType: string; ValueName: "URL Protocol"; ValueData: ""
Root: HKCU; Subkey: "Software\Classes\{#StoreScheme}\DefaultIcon"; ValueType: string; ValueName: ""; ValueData: """{app}\{#AppExeName}"",0"
Root: HKCU; Subkey: "Software\Classes\{#StoreScheme}\shell\open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\{#AppExeName}"" ""%1"""

[Code]
const
  CliPath = '%USERPROFILE%\.skilldeck\bin';
  Ownership = 'OwnsCliPath';

var
  Upgrading: Boolean;
  WasMarked: Boolean;
  WasOwned: Cardinal;

function UninstallKey: String;
begin
  Result := 'Software\Microsoft\Windows\CurrentVersion\Uninstall\' +
    ExpandConstant('{#SetupSetting("AppId")}') + '_is1';
end;

procedure InitializeWizard;
var
  Explanation: TNewStaticText;
begin
  Explanation := TNewStaticText.Create(WizardForm);
  with Explanation do
  begin
    Parent := WizardForm.SelectTasksPage;
    AutoSize := False;
    WordWrap := True;
    Left := WizardForm.TasksList.Left;
    Width := WizardForm.TasksList.Width;
    Caption := 'Adds ' + CliPath + ' to the PATH of your Windows account ' +
      'only, so terminals and AI agents can run skilldeck. It is added at the ' +
      'end, so any other program named skilldeck keeps priority. Open a new ' +
      'terminal after setup. Uninstalling SkillDeck removes the entry if ' +
      'setup added it.';
    AdjustHeight;
    Top := WizardForm.TasksList.Top + WizardForm.TasksList.Height - Height;
    WizardForm.TasksList.Height := Top - WizardForm.TasksList.Top - ScaleY(8);
  end;
end;

procedure RemoveOwnedCliPath;
var
  Current, Remaining, Entry: String;
  Separator: Integer;
  Kept: Boolean;
begin
  if not RegQueryStringValue(HKCU, 'Environment', 'Path', Current) then exit;

  if Pos(';' + Uppercase(CliPath) + ';', ';' + Uppercase(Current) + ';') = 0 then exit;
  Remaining := Current + ';';
  Kept := False;
  Current := '';
  while Remaining <> '' do
  begin
    Separator := Pos(';', Remaining);
    Entry := Copy(Remaining, 1, Separator - 1);
    Delete(Remaining, 1, Separator);
    if CompareText(Entry, CliPath) <> 0 then
    begin
      if Kept then Current := Current + ';';
      Current := Current + Entry;
      Kept := True;
    end;
  end;
  if Current = '' then
  begin
    if not RegDeleteValue(HKCU, 'Environment', 'Path') then
      RaiseException(SysErrorMessage(DLLGetLastError));
  end
  else if not RegWriteExpandStringValue(HKCU, 'Environment', 'Path', Current) then
    RaiseException(SysErrorMessage(DLLGetLastError));
end;

procedure CurStepChanged(CurStep: TSetupStep);
var
  Current, Entries, Expanded: String;
  Owned: Cardinal;
begin
  if CurStep = ssInstall then
  begin
    Upgrading := RegValueExists(HKCU, UninstallKey, 'UninstallString');
    WasMarked := RegQueryDWordValue(HKCU, UninstallKey, Ownership, WasOwned);
  end
  else if CurStep = ssPostInstall then
  begin
    if not WizardIsTaskSelected('clipath') then
    begin
      if Upgrading and WasMarked and (WasOwned = 1) then RemoveOwnedCliPath;
      if not RegWriteDWordValue(HKCU, UninstallKey, Ownership, 0) then
        RaiseException(SysErrorMessage(DLLGetLastError));
      exit;
    end;
    if not RegQueryStringValue(HKCU, 'Environment', 'Path', Current) then
    begin
      if RegValueExists(HKCU, 'Environment', 'Path') then exit;
      Current := '';
    end;
    Entries := ';' + Current + ';';
    Expanded := ExpandConstant('{%USERPROFILE}') + '\.skilldeck\bin';
    Owned := 0;
    if (Pos(';' + Uppercase(CliPath) + ';', Uppercase(Entries)) = 0) and
       (Pos(';' + Uppercase(Expanded) + ';', Uppercase(Entries)) = 0) then
    begin
      if Current <> '' then Current := Current + ';';
      if not RegWriteExpandStringValue(HKCU, 'Environment', 'Path', Current + CliPath) then
        RaiseException(SysErrorMessage(DLLGetLastError));
      Owned := 1;
    end
    else if WasMarked then
      Owned := WasOwned
    // Legacy installers tracked no ownership; on upgrade assume the exact literal was installer-owned.
    else if Upgrading and (Pos(';' + CliPath + ';', Entries) <> 0) then
      Owned := 1;
    if not RegWriteDWordValue(HKCU, UninstallKey, Ownership, Owned) then
      RaiseException(SysErrorMessage(DLLGetLastError));
  end;
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
var
  Owned: Cardinal;
begin
  { Inno removes the AppId key and broadcasts ChangesEnvironment after this step. }
  if CurUninstallStep <> usUninstall then exit;
  if not RegQueryDWordValue(HKCU, UninstallKey, Ownership, Owned) then exit;
  if Owned = 1 then RemoveOwnedCliPath;
end;
#endif
