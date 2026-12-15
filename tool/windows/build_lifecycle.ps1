# Only transform disposable build inputs, never the checked-out installer.
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
if ($env:RUNNER_ENVIRONMENT -ne 'github-hosted') { throw 'Hosted runner required.' }
$logs = New-Item -ItemType Directory dist\lifecycle
$installers = New-Item -ItemType Directory dist\installers
$src = New-Item -ItemType Directory "$env:RUNNER_TEMP\t110"
$archive = "$env:RUNNER_TEMP\t110.tar"
git archive --output=$archive HEAD
tar -xf $archive -C $src.FullName

$iscc = "$([Environment]::GetFolderPath('ProgramFilesX86'))\Inno Setup 6\ISCC.exe"
if (!(Test-Path $iscc)) { choco install innosetup --version=6.4.3 -y --no-progress }
(Get-Item $iscc).VersionInfo.FileVersion | Set-Content "$logs\inno-version.log"

function Replace-Once($file, $old, $new) {
  $text = (Get-Content -Raw -LiteralPath $file).Replace("`r`n", "`n")
  if ($text.Split([string[]]@($old), [StringSplitOptions]::None).Count -ne 2) {
    throw "Unexpected fixture input in $file"
  }
  Set-Content -LiteralPath $file -Value $text.Replace($old, $new) -NoNewline
}

Push-Location "$src\skilldeck-app"
$rc = 'windows\runner\Runner.rc'
foreach ($field in 'ProductName','FileDescription','InternalName') {
  Replace-Once $rc "VALUE ""$field"", ""SkillDeck""" "VALUE ""$field"", ""SkillDeck Lifecycle Test"""
}
Replace-Once windows\runner\main.cpp 'SkillDeck.SingleInstance' 'SkillDeck.LifecycleTest.SingleInstance'
Replace-Once windows\runner\main.cpp 'L"SkillDeck"' 'L"SkillDeck Lifecycle Test"'
Replace-Once ..\packages\skilldeck_cli\lib\src\protocol\discovery.dart "'.skilldeck'" "'.skilldeck-lifecycle-test'"
$iss = 'windows\packaging\inno\lifecycle.iss'
Copy-Item windows\packaging\inno\skilldeck.iss $iss
# Only the disposable Lifecycle Test archive handles the test protocol.
Replace-Once $iss '#define StoreScheme "skilldeck"' '#define StoreScheme "skilldeck-lifecycle-test"'
Replace-Once windows\runner\flutter_window.cpp '"skilldeck://"' '"skilldeck-lifecycle-test://"'
$hostFile = 'lib\features\store\presentation\store_deep_link.dart'
Replace-Once $hostFile "'skilldeck';" "'skilldeck-lifecycle-test';"
Replace-Once $hostFile "import 'dart:async';" "import 'dart:async';`nimport 'dart:io';"
Replace-Once $hostFile '    _events++;' @'
    if (slug == 'test-cold' || slug == 'test-warm') {
      final receipt = File('${Platform.environment['LOCALAPPDATA']}\\$slug.tmp');
      receipt.writeAsStringSync('$pid');
      receipt.renameSync('${receipt.path}.received');
    }
    _events++;
'@
# Frozen at merge base 0e223c8e; the workflow checkout is shallow.
$legacy = 'windows\packaging\inno\legacy.iss'
Copy-Item ..\tool\windows\fixtures\legacy.iss $legacy
foreach ($scriptFile in $iss,$legacy) {
  Replace-Once $scriptFile '#define AppName "SkillDeck"' '#define AppName "SkillDeck Lifecycle Test"'
  Replace-Once $scriptFile '4B88C1CF-8933-4C84-BDCE-1980AA1C73A4' '75BB3E41-929B-4532-A264-B4EF236CFE71'
  Replace-Once $scriptFile "Programs\SkillDeck`n" "Programs\SkillDeckLifecycleTest`n"
  (Get-Content -Raw $scriptFile).Replace('.skilldeck\bin','.skilldeck-lifecycle-test\bin') | Set-Content $scriptFile
}

# Initiate the foreground check only during verify_update, never during tray tests.
$init = 'unawaited(ref.read(appUpdateCoordinatorProvider)?.initialize());'
Replace-Once lib\app\skills_manager_app.dart $init @"
$init
      if (Platform.environment['T110_UPDATE'] == '1') {
        Future<void>.delayed(const Duration(seconds: 8), () async {
          await ref.read(appUpdateCoordinatorProvider)?.checkForUpdates();
        });
      }
"@

$key = [Security.Cryptography.DSA]::Create(1024)
try {
  $key.ExportSubjectPublicKeyInfoPem() | Set-Content windows\runner\resources\winsparkle_dsa_pub.pem -Encoding ascii
  flutter config --enable-windows-desktop
  flutter pub get --enforce-lockfile
  foreach ($n in 1,2) {
    flutter build windows --release --no-pub --build-name="0.0.$n" --build-number=$n `
      "--dart-define=SKILLDECK_VERSION=0.0.$n" "--dart-define=SKILLDECK_BUILD_VERSION=0.0.$n+$n" `
      --dart-define=SKILLDECK_UPDATE_FEED_URL=http://127.0.0.1:5013/appcast.xml
    $bundle = "$PWD\build\windows\x64\runner\Release"
    $info = (Get-Item "$bundle\SkillDeck.exe").VersionInfo
    if ($info.ProductName -ne 'SkillDeck Lifecycle Test' -or $info.FileVersion -ne "0.0.$n.$n") {
      throw "Unexpected build identity or version: $($info.FileVersion)"
    }
    if ($n -eq 1) {
      & $iscc "/DSourceDir=$bundle" "/DOutputDir=$installers" /Flegacy /DAppVersion=0.0.1.1 $legacy | Tee-Object "$logs\iscc-legacy.log"
    }
    & $iscc "/DSourceDir=$bundle" "/DOutputDir=$installers" "/DAppVersion=0.0.$n.$n" $iss | Tee-Object "$logs\iscc-$n.log"
  }
  # Match create_update_fixture.py's WinSparkle double SHA-1, without exporting the private key.
  $exe = "$installers\skilldeck-0.0.2.2-windows-x64-setup.exe"
  $digest = [Convert]::FromHexString((Get-FileHash $exe -Algorithm SHA1).Hash)
  $format = [Security.Cryptography.DSASignatureFormat]::Rfc3279DerSequence
  $signature = $key.SignData($digest, [Security.Cryptography.HashAlgorithmName]::SHA1, $format)
  [IO.File]::WriteAllBytes("$installers\installer.dsa", $signature)
  Pop-Location
  python -c 'import sys; from pathlib import Path; from tool.windows.create_update_fixture import write_feed; p=Path(sys.argv[1]); write_feed(p, p.with_name("installer.dsa").read_bytes())' $exe
} finally {
  $key.Dispose()
}
