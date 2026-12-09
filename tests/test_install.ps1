$ErrorActionPreference = "Stop"

$repoRoot = Split-Path -Parent $PSScriptRoot
$installer = Join-Path $repoRoot "install.ps1"
$tmpRoot = Join-Path $env:TEMP ("sa_installer_test_" + [guid]::NewGuid().ToString("N").Substring(0, 8))

function Assert-True($cond, $msg) {
    if (-not $cond) { throw "ASSERTION FAILED: $msg" }
}

try {
    New-Item -ItemType Directory -Force -Path $tmpRoot | Out-Null

    # Build synthetic release zips (including core files checked by Test-ModUpToDate)
    $pkgSrc = Join-Path $tmpRoot "pkg_src\SpireAdvisor-v1.7.4-STS2-v0.114.0\mod\SpireAdvisor"
    New-Item -ItemType Directory -Force -Path (Join-Path $pkgSrc "server") | Out-Null
    New-Item -ItemType Directory -Force -Path (Join-Path $pkgSrc "vocab") | Out-Null
    Set-Content -Path (Join-Path $pkgSrc "SpireAdvisor.dll") -Value "dummy-dll"
    Set-Content -Path (Join-Path $pkgSrc "SpireAdvisor.json") -Value '{"id":"SpireAdvisor","version":"1.7.4"}'
    Set-Content -Path (Join-Path $pkgSrc "server\advisor_server.py") -Value "# dummy"
    Set-Content -Path (Join-Path $pkgSrc "vocab\vocab.json") -Value "{}"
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

    # Test 0: Pure ASCII / no UTF-8 BOM (required for `irm ... | iex` in PowerShell 5.1)
    Write-Host "[Test 0] Pure ASCII & iex parse check..."
    $rawBytes = [System.IO.File]::ReadAllBytes($installer)
    Assert-True ($rawBytes.Length -ge 3 -and -not ($rawBytes[0] -eq 0xEF -and $rawBytes[1] -eq 0xBB -and $rawBytes[2] -eq 0xBF)) "install.ps1 must not have UTF-8 BOM"
    Assert-True ((@($rawBytes | Where-Object { $_ -gt 127 })).Count -eq 0) "install.ps1 must be pure ASCII"
    $rawText = [System.Text.Encoding]::UTF8.GetString($rawBytes)
    $parseErrors = $null
    [void][System.Management.Automation.Language.Parser]::ParseInput($rawText, [ref]$null, [ref]$parseErrors)
    Assert-True ($parseErrors.Count -eq 0) "install.ps1 must parse cleanly via raw string (iex)"

    # Test 1: Fresh offline install (en)
    Write-Host "[Test 1] Fresh offline install..."
    & $installer -gamedir $gameDir -modelsdir $modelsDir -localadvisorzip $advZip -localweightspath $wZip -lang en -yes
    Assert-True (Test-Path (Join-Path $gameDir "mods\SpireAdvisor\SpireAdvisor.dll")) "SpireAdvisor.dll installed"
    Assert-True (Test-Path (Join-Path $modelsDir "IRONCLAD-test.pt")) "IRONCLAD-test.pt installed"
    Assert-True (Test-Path (Join-Path $modelsDir "SILENT-test.pt")) "SILENT-test.pt installed"
    Assert-True (Test-Path (Join-Path $otherMod "keep.txt")) "OtherMod untouched"

    # Test 2: Smart skip when already up-to-date, and -Force reinstall
    Write-Host "[Test 2] Smart skip & -Force reinstall..."
    Set-Content -Path (Join-Path $gameDir "mods\SpireAdvisor\SpireAdvisor.config.json") -Value '{"scan_interval_ms":99}'
    New-Item -ItemType Directory -Force -Path (Join-Path $gameDir "mods\SpireAdvisor\models") | Out-Null
    Set-Content -Path (Join-Path $gameDir "mods\SpireAdvisor\models\custom.pt") -Value "keep-me"
    Set-Content -Path (Join-Path $gameDir "mods\SpireAdvisor\sentinel.txt") -Value "skip-check"

    & $installer -gamedir $gameDir -modelsdir $modelsDir -localadvisorzip $advZip -roles none -lang zh -yes
    Assert-True (Test-Path (Join-Path $gameDir "mods\SpireAdvisor\sentinel.txt")) "Up-to-date mod skipped reinstall"

    & $installer -gamedir $gameDir -modelsdir $modelsDir -localadvisorzip $advZip -roles none -force -lang en -yes
    Assert-True (-not (Test-Path (Join-Path $gameDir "mods\SpireAdvisor\sentinel.txt"))) "-Force reinstalled mod"
    $cfg = Get-Content (Join-Path $gameDir "mods\SpireAdvisor\SpireAdvisor.config.json") -Raw
    Assert-True ($cfg -match '99') "Existing config preserved on -Force"
    Assert-True (Test-Path (Join-Path $gameDir "mods\SpireAdvisor\models\custom.pt")) "Existing mod-local models preserved on -Force"

    # Test 3: Broken install auto-repair (missing core file)
    Write-Host "[Test 3] Broken install auto-repair..."
    Remove-Item -Force (Join-Path $gameDir "mods\SpireAdvisor\server\advisor_server.py")
    & $installer -gamedir $gameDir -modelsdir $modelsDir -localadvisorzip $advZip -roles none -lang zh -yes
    Assert-True (Test-Path (Join-Path $gameDir "mods\SpireAdvisor\server\advisor_server.py")) "Missing core file repaired automatically"

    # Test 4: Game version mismatch rejected
    Write-Host "[Test 4] Version mismatch rejection..."
    Set-Content -Path (Join-Path $gameDir "release_info.json") -Value '{"version":"v0.999.0","commit":"deadbeef"}'
    $failed = $false
    try {
        & $installer -gamedir $gameDir -modelsdir $modelsDir -localadvisorzip $advZip -roles none -yes
    } catch {
        $failed = $true
    }
    Assert-True $failed "Version mismatch must throw"

    # Test 5: Uninstall keeps data by default, -PurgeData removes it
    Write-Host "[Test 5] Uninstall & PurgeData..."
    & $installer -gamedir $gameDir -modelsdir $modelsDir -uninstall -yes
    Assert-True (-not (Test-Path (Join-Path $gameDir "mods\SpireAdvisor"))) "Mod removed"
    Assert-True (Test-Path (Join-Path $modelsDir "IRONCLAD-test.pt")) "Models kept without -purgedata"
    Assert-True (Test-Path (Join-Path $otherMod "keep.txt")) "OtherMod still untouched"

    & $installer -gamedir $gameDir -modelsdir $modelsDir -uninstall -purgedata -yes
    Assert-True (-not (Test-Path $appData)) "AppData purged with -PurgeData"

    # Test 6: Pre-flight writability check fails fast with clear hint
    Write-Host "[Test 6] Pre-flight writability check..."
    Set-Content -Path (Join-Path $gameDir "release_info.json") -Value '{"version":"v0.114.0","commit":"a7b9a9c0"}'
    $blockedParent = Join-Path $tmpRoot "not_a_dir.txt"
    Set-Content -Path $blockedParent -Value "blocker"
    $blockedModels = Join-Path $blockedParent "models"
    $permFailed = $false
    $permMsg = ""
    try {
        & $installer -gamedir $gameDir -modelsdir $blockedModels -localadvisorzip $advZip -localweightspath $wZip -lang en -yes
    } catch {
        $permFailed = $true
        $permMsg = $_.Exception.Message
    }
    Assert-True $permFailed "Non-writable modelsdir must throw before install"
    Assert-True ($permMsg -match 'No write permission' -and $permMsg -match '-modelsdir') "Permission error includes clear hint ($permMsg)"

    # Test 7: Missing drive in Steam libraryfolders.vdf does not crash Find-Sts2GameDir
    Write-Host "[Test 7] Missing drive tolerance in Find-Sts2GameDir..."
    $fakeSteamLib = Join-Path $tmpRoot "FakeSteamLib"
    $fakeSts2 = Join-Path $fakeSteamLib "steamapps\common\Slay the Spire 2"
    New-Item -ItemType Directory -Force -Path $fakeSts2 | Out-Null
    Set-Content -Path (Join-Path $fakeSts2 "release_info.json") -Value '{"version":"v0.114.0","commit":"a7b9a9c0"}'
    $ast = [System.Management.Automation.Language.Parser]::ParseInput($rawText, [ref]$null, [ref]$null)
    $findFnAst = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Find-Sts2GameDir' }, $false)
    Assert-True ($null -ne $findFnAst) "Found Find-Sts2GameDir AST"
    $foundDir = & {
        $ErrorActionPreference = "Stop"
        Invoke-Expression $findFnAst.Extent.Text
        function Get-SteamLibraryPaths { return @("Q:\NonExistentSteamDrive", $fakeSteamLib) }
        Find-Sts2GameDir -explicit_dir ""
    }
    Assert-True ($foundDir -eq $fakeSts2) "Find-Sts2GameDir skipped missing drive Q: and found $fakeSts2"

    # Test 8: Interactive models directory selection (1=default, 2=mod-local, 3=custom/drag-drop)
    Write-Host "[Test 8] Interactive models directory selection..."
    $resModelsAst = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Resolve-ModelsDirInteractive' }, $false)
    Assert-True ($null -ne $resModelsAst) "Found Resolve-ModelsDirInteractive AST"
    $runModelsChoice = {
        param([string[]]$inputs)
        $idx = 0
        $q = $inputs
        & {
            $ErrorActionPreference = "Stop"
            function T($k, $a = @()) { return $k }
            function Read-Host($p) {
                $val = $q[$script:readIdx]
                $script:readIdx++
                return $val
            }
            $script:readIdx = 0
            Invoke-Expression $resModelsAst.Extent.Text
            Resolve-ModelsDirInteractive -default_models_dir "C:\Default\models" -game_root "G:\Game"
        }
    }
    Assert-True ((& $runModelsChoice @("")) -eq "C:\Default\models") "Enter defaults to user models dir"
    Assert-True ((& $runModelsChoice @("2")) -eq "G:\Game\mods\SpireAdvisor\models") "Option 2 selects mod-local models dir"
    Assert-True ((& $runModelsChoice @("3", '"D:\Custom Models\"')) -eq "D:\Custom Models") "Option 3 strips quotes & trailing slash"
    Assert-True ((& $runModelsChoice @('"E:\DirectDrop"')) -eq "E:\DirectDrop") "Direct pasted/dragged path accepted"

    # Test 9: Move-ModelsDirectory and Invoke-UninstallModelsOnly
    Write-Host "[Test 9] Move models directory & uninstall models only..."
    $srcModels = Join-Path $tmpRoot "MoveSrc\models"
    $dstModels = Join-Path $tmpRoot "MoveDst\models"
    New-Item -ItemType Directory -Force -Path $srcModels | Out-Null
    Set-Content -Path (Join-Path $srcModels "IRONCLAD-test.pt") -Value "pt-data-1"
    Set-Content -Path (Join-Path $srcModels "SILENT-test.pt") -Value "pt-data-2"
    $assertWritableAst = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Assert-DirectoryWritable' }, $false)
    $moveFnAst = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Move-ModelsDirectory' }, $false)
    $uninstModelsAst = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Invoke-UninstallModelsOnly' }, $false)
    Assert-True ($null -ne $moveFnAst -and $null -ne $uninstModelsAst) "Found Move-ModelsDirectory and Invoke-UninstallModelsOnly ASTs"
    & {
        $ErrorActionPreference = "Stop"
        function T($k, $a = @()) { return $k }
        function Write-Ok($m) {}
        function Write-Warn($m) {}
        Invoke-Expression $assertWritableAst.Extent.Text
        Invoke-Expression $moveFnAst.Extent.Text
        Invoke-Expression $uninstModelsAst.Extent.Text
        Move-ModelsDirectory -source_dir $srcModels -target_dir $dstModels
    }
    Assert-True (-not (Test-Path $srcModels)) "Empty source models dir removed after move"
    Assert-True (Test-Path (Join-Path $dstModels "IRONCLAD-test.pt")) "IRONCLAD-test.pt moved to dst"
    Assert-True (Test-Path (Join-Path $dstModels "SILENT-test.pt")) "SILENT-test.pt moved to dst"

    & {
        $ErrorActionPreference = "Stop"
        function T($k, $a = @()) { return $k }
        function Write-Ok($m) {}
        function Write-Warn($m) {}
        Invoke-Expression $uninstModelsAst.Extent.Text
        Invoke-UninstallModelsOnly -target_models_dir $dstModels
    }
    Assert-True (-not (Test-Path $dstModels)) "Models uninstalled and empty dst dir removed"

    Write-Host ""
    Write-Host "ALL SMOKE TESTS PASSED!" -ForegroundColor Green
} finally {
    if (Test-Path $tmpRoot) {
        Remove-Item -Recurse -Force -ErrorAction SilentlyContinue $tmpRoot
    }
}
