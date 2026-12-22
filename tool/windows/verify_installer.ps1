$ErrorActionPreference = 'Stop'
if ($env:RUNNER_ENVIRONMENT -ne 'github-hosted') { throw 'Hosted runner required.' }
$logs = "$PWD\dist\lifecycle"
$setup = "$PWD\dist\installers\skilldeck-0.0.1.1-windows-x64-setup.exe"
$legacy = "$PWD\dist\installers\legacy.exe"
$update = "$PWD\dist\installers\skilldeck-0.0.2.2-windows-x64-setup.exe"
$literal = '%USERPROFILE%\.skilldeck-lifecycle-test\bin'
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
$scheme = 'skilldeck-lifecycle-test'
$protocol = "HKCU:\Software\Classes\$scheme"

function Test-StoreRegistration($phase) {
  $checks = @{
    friendlyName = ((Get-Item $protocol).GetValue('') -ceq 'URL:SkillDeck')
    urlProtocol = ((Get-Item $protocol).GetValue('URL Protocol') -ceq '')
    icon = ((Get-Item "$protocol\DefaultIcon").GetValue('') -eq """$app"",0")
    command = ((Get-Item "$protocol\shell\open\command").GetValue('') -eq """$app"" ""%1""")
  }
  Record $phase ($checks.Values -notcontains $false) $checks
  if (!$checks.command) { throw 'Unexpected Store handler.' }
}

function Test-StoreLinks {
  $firstId = $null
  foreach ($phase in 'cold','warm') {
    $file = "test-$phase.tmp.received"
    $watcher = [IO.FileSystemWatcher]::new($env:LOCALAPPDATA, $file)
    Register-ObjectEvent $watcher Renamed -SourceIdentifier "store-$phase"
    try {
      $watcher.EnableRaisingEvents = $true
      cmd.exe /d /c "start `"`" `"${scheme}://store/test-$phase`""
      $receipt = Wait-Event -SourceIdentifier "store-$phase" -Timeout 30
      $receivedId = if ($receipt) {
        [int](Get-Content -Raw (Join-Path $watcher.Path $file))
      }
      # The sender may still be returning from SendMessageTimeout.
      if ($firstId) {
        Get-Process SkillDeck -ErrorAction SilentlyContinue | Where-Object {
          $_.Path -eq $app -and $_.Id -ne $firstId
        } | ForEach-Object { [void]$_.WaitForExit(5000) }
      }
      $running = @(Get-Process SkillDeck -ErrorAction SilentlyContinue | Where-Object Path -eq $app)
      if ($phase -eq 'cold') { $firstId = $receivedId }
      $ok = $receivedId -and $receivedId -eq $firstId -and $running.Count -eq 1 -and $running[0].Id -eq $firstId
      Record "store-$phase" $ok @{receivedBy=$receivedId; processes=$running.Count; original=$firstId}
    } finally {
      Unregister-Event -SourceIdentifier "store-$phase"
      $watcher.Dispose()
    }
  }
}

function Count-Entry {
  return @($user.GetValue('Path', '') -split ';' | Where-Object { $_ -eq $cli }).Count
}

function Record($check, $ok, $evidence) {
  $status = if ($ok) { 'passed' } else { 'failed' }
  $detail = ''
  if (!$ok) { $script:failed = $true }
  @{check=$check; status=$status; detail=$detail; evidence=$evidence} |
    ConvertTo-Json -Depth 4 | Set-Content "$logs\$check.result.json"
  "- $check : $status $detail" >> $env:GITHUB_STEP_SUMMARY
}

function Run-Setup($exe, $phase, $tasks = '') {
  # Uninstall continues in a temporary child. Only installation can launch the App.
  $p = Start-Process $exe -ArgumentList "/VERYSILENT $tasks /SP- /SUPPRESSMSGBOXES /NORESTART /LOG=""$logs\$phase.log""" -PassThru -Wait:($phase -like 'uninstall*')
  if (!$p.WaitForExit(60000) -or $p.ExitCode -ne 0) { throw "$phase failed" }
}

function Install($phase, $installer = $setup, $version = '0.0.1.1', $tasks = '', $expectedCount = 1) {
  if ((Get-Item $installer).VersionInfo.FileDescription -notlike "$name*") { throw 'Wrong installer identity.' }
  Run-Setup $installer $phase $tasks
  $info = (Get-Item $app).VersionInfo
  if ($info.ProductName -ne $name -or $info.FileVersion -ne $version) { throw 'Wrong fixture installed.' }
  # Inno may start a nowait child. The scenarios each require a fresh launch.
  Get-Process SkillDeck -ErrorAction SilentlyContinue | Where-Object Path -eq $app | ForEach-Object {
    $_.Kill()
    if (!$_.WaitForExit(5000)) { throw 'Setup child did not exit.' }
  }
  $target = (New-Object -ComObject WScript.Shell).CreateShortcut($link).TargetPath
  $checks = @{
    directory = (Test-Path $app)
    shortcut = ($target -eq $app)
    registry = ((Get-ItemPropertyValue $reg DisplayVersion) -eq $version)
    pathCount = Count-Entry
  }
  Record $phase ($checks.directory -and $checks.shortcut -and $checks.registry -and $checks.pathCount -eq $expectedCount) $checks
}

function Uninstall($phase) {
  if ((Get-Item $app).VersionInfo.ProductName -ne $name) { throw 'Not the test identity.' }
  Run-Setup "$dir\unins000.exe" $phase
  $left = @{directory=(Test-Path $dir); shortcut=(Test-Path $link); registry=(Test-Path $reg)}
  Record $phase (!$left.directory -and !$left.shortcut -and !$left.registry) $left
}

if ((Get-Item $setup).VersionInfo.FileDescription -notlike "$name*" -or
    (Get-Process SkillDeck -ErrorAction SilentlyContinue) -or (Count-Entry) -or
    (Test-Path $protocol) -or (Test-Path $dir) -or (Test-Path $reg) -or (Test-Path $link) -or (Test-Path $data) -or (Test-Path $cli)) {
  throw 'Expected a clean runner and isolated installer.'
}
Install 'install'
Test-StoreRegistration 'store-register'
try {
  Test-StoreLinks
} finally {
  Get-Process SkillDeck -ErrorAction SilentlyContinue | Where-Object Path -eq $app | ForEach-Object {
    $_.Kill()
    if (!$_.WaitForExit(5000)) { throw 'Store fixture did not exit.' }
  }
}
$installed = Count-Entry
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

function Test-SelfUpdate($phase, $scenario, $expected) {
  $before = $user.GetValue('Path', '', 'DoNotExpandEnvironmentNames')
  $server = Start-Process python.exe -ArgumentList '-u -m http.server 5013 --bind 127.0.0.1 --directory dist\installers' -PassThru -RedirectStandardError "$logs\$phase-feed.log"
  try {
    pwsh -NoProfile -File "$PSScriptRoot\verify_update.ps1" -Root $PWD -Scenario $scenario
    if ($LASTEXITCODE -ne 0) { throw "Self-update failed for $phase" }
  } finally {
    if (!$server.HasExited) { $server.Kill(); $server.WaitForExit() }
  }
  $requests = Get-Content -Raw "$logs\$phase-feed.log"
  $upgrade = @{
    feed = ($requests -match 'GET /appcast\.xml HTTP/[\d.]+" 200')
    download = ($requests -match 'GET /skilldeck-0\.0\.2\.2-windows-x64-setup\.exe HTTP/[\d.]+" 200')
    version = (Get-ItemPropertyValue $reg DisplayVersion)
    owned = Get-ItemPropertyValue $reg OwnsCliPath
    unchanged = $user.GetValue('Path', '', 'DoNotExpandEnvironmentNames') -ceq $before
    pathCount = Count-Entry
  }
  Record $phase ($upgrade.feed -and $upgrade.download -and $upgrade.version -eq '0.0.2.2' -and $upgrade.unchanged -and $upgrade.pathCount -eq $expected -and $upgrade.owned -eq $expected) $upgrade
}

Test-SelfUpdate 'upgrade' 'update-visible' 1
$upgraded = Count-Entry
Test-StoreRegistration 'store-upgrade'
Uninstall 'uninstall'
Record 'store-unregister' (!(Test-Path $protocol)) @{removed=(!(Test-Path $protocol))}
$count = Count-Entry
$restored = $user.GetValue('Path', '', 'DoNotExpandEnvironmentNames') -ceq $original
Record 'uninstall-owned-path' ($count -eq 0 -and $restored) @{
  before=0; installed=$installed; upgraded=$upgraded; after=$count; restored=$restored
}
# No [UninstallDelete] for the profile or the CLI copy: record names, never file contents.
$kept = @{
  marker = ((Get-FileHash "$data\t110.txt" -ErrorAction SilentlyContinue).Hash -eq $marker)
  profile = @(Get-ChildItem $data -Name -ErrorAction SilentlyContinue)
  cli = (Test-Path "$cli\skilldeck.exe")
}
Record 'retained-data' ($kept.marker -and $kept.cli) $kept

foreach ($case in 'preexisting','literal') {
  $entry = if ($case -eq 'literal') { $literal } else { $cli }
  $seed = "$original;$entry"
  Set-ItemProperty 'HKCU:\Environment' Path $seed -Type ExpandString
  if ((Count-Entry) -ne 1) { throw 'Cannot seed test entry.' }
  Install "install-$case"
  $installed = Count-Entry
  Install "upgrade-$case" $update '0.0.2.2'
  $upgraded = Count-Entry
  $owned = Get-ItemPropertyValue $reg OwnsCliPath
  Install "opt-out-$case" $update '0.0.2.2' '/MERGETASKS="!clipath"'
  $preserved = $user.GetValue('Path', '', 'DoNotExpandEnvironmentNames') -ceq $seed
  $stillUnowned = (Get-ItemPropertyValue $reg OwnsCliPath) -eq 0
  Uninstall "uninstall-$case"
  $count = Count-Entry
  $same = $user.GetValue('Path', '', 'DoNotExpandEnvironmentNames') -ceq $seed
  Record "preserve-$case-path" ($preserved -and $stillUnowned -and $same -and $count -eq 1 -and $owned -eq 0) @{
    before=1; installed=$installed; upgraded=$upgraded; after=$count; unchanged=$same; owned=$owned; preservedOnOptOut=$preserved; stillUnowned=$stillUnowned
  }
}

Set-ItemProperty 'HKCU:\Environment' Path $original -Type ExpandString
Install 'install-legacy' $legacy
$installed = Count-Entry
$unmarked = $null -eq (Get-Item $reg).GetValue('OwnsCliPath')
Install 'upgrade-legacy' $update '0.0.2.2'
$upgraded = Count-Entry
$owned = Get-ItemPropertyValue $reg OwnsCliPath
Uninstall 'uninstall-legacy'
$count = Count-Entry
$restored = $user.GetValue('Path', '', 'DoNotExpandEnvironmentNames') -ceq $original
Record 'legacy-upgrade-path' ($unmarked -and $owned -eq 1 -and $restored -and $count -eq 0) @{
  before=0; installed=$installed; upgraded=$upgraded; after=$count; unmarked=$unmarked; owned=$owned; restored=$restored
}

Remove-ItemProperty 'HKCU:\Environment' Path -ErrorAction SilentlyContinue
if ($user.GetValueNames() -contains 'Path') { throw 'Cannot remove test PATH.' }
Install 'install-absent'
$installed = Count-Entry
Uninstall 'uninstall-absent'
$absent = $user.GetValueNames() -notcontains 'Path'
Record 'absent-path' $absent @{before=0; installed=$installed; after=(Count-Entry); absent=$absent}

Install 'install-mixed'
Set-ItemProperty 'HKCU:\Environment' Path "C:\First;$literal;;$cli;$($literal.ToUpperInvariant());C:\Last" -Type ExpandString
Uninstall 'uninstall-mixed'
$same = $user.GetValue('Path', '', 'DoNotExpandEnvironmentNames') -ceq "C:\First;;$cli;C:\Last"
$expand = $user.GetValueKind('Path') -eq 'ExpandString'
Record 'mixed-path' ($same -and $expand) @{orderAndEntries=$same; expandString=$expand; after=(Count-Entry)}
Set-ItemProperty 'HKCU:\Environment' Path $original -Type ExpandString

$optOut = '/MERGETASKS="!clipath"'
Install 'install-unticked' -tasks $optOut -expectedCount 0
$same = $user.GetValue('Path', '', 'DoNotExpandEnvironmentNames') -ceq $original
$owned = Get-ItemPropertyValue $reg OwnsCliPath
Record 'fresh-unticked-path' ($same -and $owned -eq 0 -and (Count-Entry) -eq 0) @{
  unchanged=$same; owned=$owned; after=(Count-Entry)
}
Test-SelfUpdate 'update-unticked-path' 'update-unticked' 0
Uninstall 'uninstall-unticked'

Install 'install-ticked'
Set-ItemProperty 'HKCU:\Environment' Path "C:\First;$literal;;C:\Last" -Type ExpandString
Install 'reinstall-unticked' -tasks $optOut -expectedCount 0
$same = $user.GetValue('Path', '', 'DoNotExpandEnvironmentNames') -ceq 'C:\First;;C:\Last'
$owned = Get-ItemPropertyValue $reg OwnsCliPath
Record 'remove-on-opt-out-path' ($same -and $owned -eq 0 -and (Count-Entry) -eq 0) @{
  othersIntact=$same; owned=$owned; after=(Count-Entry)
}
Install 'reinstall-ticked' -tasks '/TASKS="clipath"'
$same = $user.GetValue('Path', '', 'DoNotExpandEnvironmentNames') -ceq "C:\First;;C:\Last;$literal"
$owned = Get-ItemPropertyValue $reg OwnsCliPath
Record 'restore-on-opt-in-path' ($same -and $owned -eq 1 -and (Count-Entry) -eq 1) @{
  appendedOnce=$same; owned=$owned; after=(Count-Entry)
}
Uninstall 'uninstall-reticked'
Set-ItemProperty 'HKCU:\Environment' Path $original -Type ExpandString
if ($failed) { throw 'Unexpected lifecycle failure. See windows-lifecycle artifact.' }
