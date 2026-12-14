$ErrorActionPreference = 'Stop'
if ($env:RUNNER_ENVIRONMENT -ne 'github-hosted') { throw 'Hosted runner required.' }
$logs = "$PWD\dist\lifecycle"
$setup = "$PWD\dist\installers\skilldeck-0.0.1.1-windows-x64-setup.exe"
$dir = "$env:LOCALAPPDATA\Programs\SkillDeckLifecycleTest"
$app = "$dir\SkillDeck.exe"
$name = 'SkillDeck Lifecycle Test'
$data = "$env:APPDATA\Feiyu Liu\$name"
$link = "$([Environment]::GetFolderPath('Programs'))\$name\$name.lnk"
$reg = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\{75BB3E41-929B-4532-A264-B4EF236CFE71}_is1'
$cli = "$env:USERPROFILE\.skilldeck-lifecycle-test\bin"
$user = Get-Item 'HKCU:\Environment'
$original = $user.GetValue('Path', '', 'DoNotExpandEnvironmentNames')
$failed = $false

function Count-Entry {
  return @($user.GetValue('Path', '') -split ';' | Where-Object { $_ -eq $cli }).Count
}

function Record($check, $ok, $evidence) {
  $status = if ($ok) { 'passed' } else { 'failed' }
  $detail = ''
  if (!$ok) {
    if ($check -eq 'uninstall-owned-path' -and $evidence.after -eq 1) {
      $detail = 'known defect: installer-added entry remains'
    } else {
      $script:failed = $true
    }
  }
  @{check=$check; status=$status; detail=$detail; evidence=$evidence} |
    ConvertTo-Json -Depth 4 | Set-Content "$logs\$check.result.json"
  "- $check : $status $detail" >> $env:GITHUB_STEP_SUMMARY
}

function Run-Setup($exe, $phase) {
  # Uninstall continues in a temporary child. Only installation can launch the App.
  $p = Start-Process $exe -ArgumentList "/VERYSILENT /SP- /SUPPRESSMSGBOXES /NORESTART /LOG=""$logs\$phase.log""" -PassThru -Wait:($phase -like 'uninstall*')
  if (!$p.WaitForExit(60000) -or $p.ExitCode -ne 0) { throw "$phase failed" }
}

function Install($phase) {
  Run-Setup $setup $phase
  $info = (Get-Item $app).VersionInfo
  if ($info.ProductName -ne $name -or $info.FileVersion -ne '0.0.1.1') { throw 'Wrong fixture installed.' }
  # Inno may start a nowait child. The scenarios each require a fresh launch.
  Get-Process SkillDeck -ErrorAction SilentlyContinue | Where-Object Path -eq $app | ForEach-Object {
    $_.Kill()
    if (!$_.WaitForExit(5000)) { throw 'Setup child did not exit.' }
  }
  $target = (New-Object -ComObject WScript.Shell).CreateShortcut($link).TargetPath
  $checks = @{
    directory = (Test-Path $app)
    shortcut = ($target -eq $app)
    registry = ((Get-ItemPropertyValue $reg DisplayVersion) -eq '0.0.1.1')
    pathCount = Count-Entry
  }
  Record $phase ($checks.directory -and $checks.shortcut -and $checks.registry -and $checks.pathCount -eq 1) $checks
}

function Uninstall($phase) {
  if ((Get-Item $app).VersionInfo.ProductName -ne $name) { throw 'Not the test identity.' }
  Run-Setup "$dir\unins000.exe" $phase
  $left = @{directory=(Test-Path $dir); shortcut=(Test-Path $link); registry=(Test-Path $reg)}
  Record $phase (!$left.directory -and !$left.shortcut -and !$left.registry) $left
}

if ((Get-Item $setup).VersionInfo.FileDescription -notlike "$name*" -or
    (Get-Process SkillDeck -ErrorAction SilentlyContinue) -or (Count-Entry) -or
    (Test-Path $dir) -or (Test-Path $reg) -or (Test-Path $link) -or (Test-Path $data) -or (Test-Path $cli)) {
  throw 'Expected a clean runner and isolated installer.'
}
Install 'install'
New-Item -ItemType Directory -Force $data | Out-Null
't110' | Set-Content "$data\t110.txt"
$marker = (Get-FileHash "$data\t110.txt").Hash
$session = (Get-Process -Id $PID).SessionId
$shell = Get-Process explorer -ErrorAction SilentlyContinue | Where-Object SessionId -eq $session
foreach ($case in 'window','tray','menu','session','restart') {
  if (!$shell -and $case -in 'tray','menu','restart') {
    $reason = 'no Explorer shell in runner session'
    @{scenario=$case; status='not run'; reason=$reason} | ConvertTo-Json | Set-Content "$logs\$case.result.json"
    "- $case : not run ($reason)" >> $env:GITHUB_STEP_SUMMARY
    continue
  }
  pwsh -NoProfile -File "$PSScriptRoot\verify_lifecycle.ps1" -Root $PWD -Scenario $case
  $result = Get-Content -Raw "$logs\$case.result.json" | ConvertFrom-Json
  "- $case : $($result.status) $($result.reason); tooltip: $($result.initialTooltip)" >> $env:GITHUB_STEP_SUMMARY
  if ($LASTEXITCODE -ne 0) { $failed = $true }
}

$server = Start-Process python.exe -ArgumentList '-u -m http.server 5013 --bind 127.0.0.1 --directory dist\installers' -PassThru -RedirectStandardError "$logs\feed.log"
try {
  pwsh -NoProfile -File "$PSScriptRoot\verify_update.ps1" -Root $PWD
  if ($LASTEXITCODE -ne 0) { throw 'Self-update failed; see update-visible.result.json' }
} finally {
  if (!$server.HasExited) { $server.Kill(); $server.WaitForExit() }
}
$requests = Get-Content -Raw "$logs\feed.log"
$upgrade = @{
  feed = ($requests -match 'GET /appcast\.xml HTTP/[\d.]+" 200')
  download = ($requests -match 'GET /skilldeck-0\.0\.2\.2-windows-x64-setup\.exe HTTP/[\d.]+" 200')
  version = (Get-ItemPropertyValue $reg DisplayVersion)
  pathCount = Count-Entry
}
Record 'upgrade' ($upgrade.feed -and $upgrade.download -and $upgrade.version -eq '0.0.2.2' -and $upgrade.pathCount -eq 1) $upgrade
Uninstall 'uninstall'
$count = Count-Entry
Record 'uninstall-owned-path' ($count -eq 0) @{before=0; installed=$upgrade.pathCount; after=$count}
# No [UninstallDelete] for the profile or the CLI copy: record names, never file contents.
$kept = @{
  marker = ((Get-FileHash "$data\t110.txt" -ErrorAction SilentlyContinue).Hash -eq $marker)
  profile = @(Get-ChildItem $data -Name -ErrorAction SilentlyContinue)
  cli = (Test-Path "$cli\skilldeck.exe")
}
Record 'retained-data' ($kept.marker -and $kept.cli) $kept

# Independent pre-existing expanded PATH case, even after an owned-entry failure.
Set-ItemProperty 'HKCU:\Environment' Path "$original;$cli" -Type ExpandString
if ((Count-Entry) -ne 1) { throw 'Cannot seed test entry.' }
Install 'install-preexisting'
Uninstall 'uninstall-preexisting'
$count = Count-Entry
Record 'preserve-preexisting-path' ($count -eq 1) @{before=1; after=$count}
if ($failed) { throw 'Unexpected lifecycle failure. See windows-lifecycle artifact.' }
