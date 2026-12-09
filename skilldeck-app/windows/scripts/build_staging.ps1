$ErrorActionPreference = 'Stop'

Push-Location (Join-Path $PSScriptRoot '../..')
try {
    flutter build windows --release --dart-define=SKILLDECK_ENV=staging
    if ($LASTEXITCODE -ne 0) {
        throw "Flutter Windows staging build failed ($LASTEXITCODE)."
    }
    $exe = 'build/windows/x64/runner/staging/Release/SkillDeckStaging.exe'
    if (-not (Test-Path -LiteralPath $exe -PathType Leaf)) {
        throw "Windows staging executable is missing: $exe"
    }
} finally {
    Pop-Location
}
