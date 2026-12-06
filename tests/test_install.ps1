$ErrorActionPreference = "Stop"

$repoRoot = Split-Path -Parent $PSScriptRoot
$installer = Join-Path $repoRoot "install.ps1"
$tmpRoot = Join-Path $env:TEMP ("sa_installer_test_" + [guid]::NewGuid().ToString("N").Substring(0, 8))

function Assert-True($cond, $msg) {
    if (-not $cond) { throw "ASSERTION FAILED: $msg" }
}

try {
    New-Item -ItemType Directory -Force -Path $tmpRoot | Out-Null

    # Build synthetic release zips
    $pkgSrc = Join-Path $tmpRoot "pkg_src\SpireAdvisor-v1.7.4-STS2-v0.114.0\mod\SpireAdvisor"
    New-Item -ItemType Directory -Force -Path $pkgSrc | Out-Null
    Set-Content -Path (Join-Path $pkgSrc "SpireAdvisor.dll") -Value "dummy-dll"
    Set-Content -Path (Join-Path $pkgSrc "SpireAdvisor.json") -Value '{"id":"SpireAdvisor","version":"1.7.4"}'
    $advZip = Join-Path $tmpRoot "SpireAdvisor-v1.7.4-STS2-v0.114.0.zip"
    Compress-Archive -Path (Join-Path $tmpRoot "pkg_src\*") -DestinationPath $advZip -Force

    $wSrc = Join-Path $tmpRoot "w_src"
    New-Item -ItemType Directory -Force -Path $wSrc | Out-Null
    Set-Content -Path (Join-Path $wSrc "IRONCLAD-test.pt") -Value "dummy-pt-1"
    Set-Content -Path (Join-Path $wSrc "SILENT-test.pt") -Value "dummy-pt-2"
    $wZip = Join-Path $tmpRoot "weights.zip"
    Compress-Archive -Path (Join-Path $wSrc "*") -DestinationPath $wZip -Force

    # Prepare synthetic game directory + other mod
    $gameDir = Join-Path $tmpRoot "FakeGame"
    $otherMod = Join-Path $gameDir "mods\OtherMod"
    New-Item -ItemType Directory -Force -Path $otherMod | Out-Null
    Set-Content -Path (Join-Path $otherMod "keep.txt") -Value "untouched"
    Set-Content -Path (Join-Path $gameDir "release_info.json") -Value '{"version":"v0.114.0","commit":"a7b9a9c0"}'

    $appData = Join-Path $tmpRoot "AppData\SpireAdvisor"
    $modelsDir = Join-Path $appData "models"

    # Test 1: Fresh offline install
    Write-Host "[Test 1] Fresh offline install..."
    & $installer -GameDir $gameDir -ModelsDir $modelsDir -LocalAdvisorZip $advZip -LocalWeightsPath $wZip -Yes
    Assert-True (Test-Path (Join-Path $gameDir "mods\SpireAdvisor\SpireAdvisor.dll")) "SpireAdvisor.dll installed"
    Assert-True (Test-Path (Join-Path $modelsDir "IRONCLAD-test.pt")) "IRONCLAD-test.pt installed"
    Assert-True (Test-Path (Join-Path $modelsDir "SILENT-test.pt")) "SILENT-test.pt installed"
    Assert-True (Test-Path (Join-Path $otherMod "keep.txt")) "OtherMod untouched"

    # Test 2: Upgrade preserves SpireAdvisor.config.json and mod-local models/
    Write-Host "[Test 2] Upgrade preservation..."
    Set-Content -Path (Join-Path $gameDir "mods\SpireAdvisor\SpireAdvisor.config.json") -Value '{"scan_interval_ms":99}'
    New-Item -ItemType Directory -Force -Path (Join-Path $gameDir "mods\SpireAdvisor\models") | Out-Null
    Set-Content -Path (Join-Path $gameDir "mods\SpireAdvisor\models\custom.pt") -Value "keep-me"
    & $installer -GameDir $gameDir -ModelsDir $modelsDir -LocalAdvisorZip $advZip -Roles none -Yes
    $cfg = Get-Content (Join-Path $gameDir "mods\SpireAdvisor\SpireAdvisor.config.json") -Raw
    Assert-True ($cfg -match '99') "Existing config preserved"
    Assert-True (Test-Path (Join-Path $gameDir "mods\SpireAdvisor\models\custom.pt")) "Existing mod-local models preserved"

    # Test 3: Game version mismatch rejected
    Write-Host "[Test 3] Version mismatch rejection..."
    Set-Content -Path (Join-Path $gameDir "release_info.json") -Value '{"version":"v0.999.0","commit":"deadbeef"}'
    $failed = $false
    try {
        & $installer -GameDir $gameDir -ModelsDir $modelsDir -LocalAdvisorZip $advZip -Roles none -Yes
    } catch {
        $failed = $true
    }
    Assert-True $failed "Version mismatch must throw"

    # Test 4: Uninstall keeps data by default, -PurgeData removes it
    Write-Host "[Test 4] Uninstall & PurgeData..."
    & $installer -GameDir $gameDir -ModelsDir $modelsDir -Uninstall -Yes
    Assert-True (-not (Test-Path (Join-Path $gameDir "mods\SpireAdvisor"))) "Mod removed"
    Assert-True (Test-Path (Join-Path $modelsDir "IRONCLAD-test.pt")) "Models kept without -PurgeData"
    Assert-True (Test-Path (Join-Path $otherMod "keep.txt")) "OtherMod still untouched"

    & $installer -GameDir $gameDir -ModelsDir $modelsDir -Uninstall -PurgeData -Yes
    Assert-True (-not (Test-Path $appData)) "AppData purged with -PurgeData"

    Write-Host ""
    Write-Host "ALL SMOKE TESTS PASSED!" -ForegroundColor Green
} finally {
    if (Test-Path $tmpRoot) {
        Remove-Item -Recurse -Force -ErrorAction SilentlyContinue $tmpRoot
    }
}
