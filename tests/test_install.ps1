$ErrorActionPreference = "Stop"

$repoRoot = Split-Path -Parent $PSScriptRoot
$installer = Join-Path $repoRoot "install.ps1"
$tmpRoot = Join-Path $env:TEMP ("sa_installer_test_" + [guid]::NewGuid().ToString("N").Substring(0, 8))
$origLocalAppData = $env:LOCALAPPDATA

function Assert-True($cond, $msg) {
    if (-not $cond) { throw "ASSERTION FAILED: $msg" }
}

try {
    New-Item -ItemType Directory -Force -Path $tmpRoot | Out-Null
    $isolatedLocalAppData = Join-Path $tmpRoot "LocalAppData"
    New-Item -ItemType Directory -Force -Path $isolatedLocalAppData | Out-Null
    $env:LOCALAPPDATA = $isolatedLocalAppData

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

    $sentinelDefaultModels = Join-Path $isolatedLocalAppData "SpireAdvisor\models"
    New-Item -ItemType Directory -Force -Path $sentinelDefaultModels | Out-Null
    $sentinelFile = Join-Path $sentinelDefaultModels "keep-default.pt"
    Set-Content -Path $sentinelFile -Value "keep"

    & $installer -gamedir $gameDir -modelsdir $modelsDir -uninstall -purgedata -yes
    Assert-True (-not (Test-Path $appData)) "AppData purged with -PurgeData"
    Assert-True (Test-Path $sentinelFile) "Default LOCALAPPDATA models must not be purged when custom -modelsdir is specified"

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
    $removeHintAst = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Remove-ItemWithHint' }, $false)
    $uninstModelsAst = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Invoke-UninstallModelsOnly' }, $false)
    Assert-True ($null -ne $moveFnAst -and $null -ne $removeHintAst -and $null -ne $uninstModelsAst) "Found Move-ModelsDirectory, Remove-ItemWithHint, and Invoke-UninstallModelsOnly ASTs"
    & {
        $ErrorActionPreference = "Stop"
        function T($k, $a = @()) { return $k }
        function Write-Ok($m) {}
        function Write-Warn($m) {}
        Invoke-Expression $assertWritableAst.Extent.Text
        Invoke-Expression $moveFnAst.Extent.Text
        Invoke-Expression $removeHintAst.Extent.Text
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
        Invoke-Expression $removeHintAst.Extent.Text
        Invoke-Expression $uninstModelsAst.Extent.Text
        Invoke-UninstallModelsOnly -target_models_dir $dstModels
    }
    Assert-True (-not (Test-Path $dstModels)) "Models uninstalled and empty dst dir removed"

    # Test 10: Security hardening (signature verify, URL/name whitelists, mandatory SHA-256)
    Write-Host "[Test 10] Security hardening & signed manifest verification..."
    $secFnNames = @('Assert-SafeAssetName', 'Assert-TrustedDownloadUrl', 'Assert-ValidMirror', 'Assert-ValidTag', 'Assert-ValidRoleName', 'Test-ChecksumsSignature', 'Convert-ManifestToRelease', 'Invoke-DownloadWithVerify')
    $secAsts = @{}
    foreach ($fn in $secFnNames) {
        $node = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $fn }, $false)
        Assert-True ($null -ne $node) "Found $fn AST"
        $secAsts[$fn] = $node.Extent.Text
    }
    $secTmp = Join-Path $tmpRoot "sec_test"
    New-Item -ItemType Directory -Force -Path $secTmp | Out-Null
    & {
        $ErrorActionPreference = "Stop"
        $ALLOWED_ASSET_NAME_REGEX = '^[A-Za-z0-9._][A-Za-z0-9._-]*$'
        $ALLOWED_DOWNLOAD_URL_REGEX = '^https://github\.com/(YuuLuo|Losmus)/'
        foreach ($txt in $secAsts.Values) { Invoke-Expression $txt }

        # Asset name validation
        Assert-True ((Assert-SafeAssetName -name "SpireAdvisor-v1.7.4-STS2-v0.114.0.zip") -eq "SpireAdvisor-v1.7.4-STS2-v0.114.0.zip") "Safe asset name allowed"
        $badNameThrew = $false
        try { [void](Assert-SafeAssetName -name "..\evil.zip") } catch { $badNameThrew = $true }
        Assert-True $badNameThrew "Path traversal asset name rejected"
        $dashNameThrew = $false
        try { [void](Assert-SafeAssetName -name "-evil.zip") } catch { $dashNameThrew = $true }
        Assert-True $dashNameThrew "Leading-dash asset name rejected"

        # Mirror / Tag / Role validation
        Assert-True ((Assert-ValidMirror -mirror_url "https://gh-proxy.com/") -eq "https://gh-proxy.com/") "HTTPS mirror allowed"
        foreach ($badMirror in @("http://gh-proxy.com/", "file:///etc/passwd", "-K /tmp/cfg", "https://a.com/ b")) {
            $threw = $false
            try { [void](Assert-ValidMirror -mirror_url $badMirror) } catch { $threw = $true }
            Assert-True $threw "Invalid mirror '$badMirror' rejected"
        }
        Assert-True ((Assert-ValidTag -tag_val "v1.7.4" -param_name "-advisortag") -eq "v1.7.4") "Valid tag allowed"
        foreach ($badTag in @("../evil", "-flag", "v1/v2", "..")) {
            $threw = $false
            try { [void](Assert-ValidTag -tag_val $badTag -param_name "-advisortag") } catch { $threw = $true }
            Assert-True $threw "Invalid tag '$badTag' rejected"
        }
        Assert-True ((Assert-ValidRoleName -role_val "ironclad") -eq "ironclad") "Valid role allowed"
        $badRoleThrew = $false
        try { [void](Assert-ValidRoleName -role_val "iron.*") } catch { $badRoleThrew = $true }
        Assert-True $badRoleThrew "Regex metacharacter role rejected"

        # URL validation
        Assert-True ((Assert-TrustedDownloadUrl -url "https://github.com/YuuLuo/spire-advisor/releases/download/v1.7.4/a.zip") -ne "") "Trusted URL allowed"
        $badUrlThrew = $false
        try { [void](Assert-TrustedDownloadUrl -url "https://evil.com/YuuLuo/a.zip") } catch { $badUrlThrew = $true }
        Assert-True $badUrlThrew "Untrusted URL rejected"

        # Missing SHA-256 rejected
        $missingShaThrew = $false
        try {
            Invoke-DownloadWithVerify -url "https://github.com/YuuLuo/spire-advisor/releases/download/v1.7.4/a.zip" -dest_path (Join-Path $secTmp "a.zip") -expected_sha256 "" -explicit_mirror ""
        } catch { $missingShaThrew = $true }
        Assert-True $missingShaThrew "Missing SHA-256 must throw"

        # RSA signature verification
        $rsa = New-Object System.Security.Cryptography.RSACryptoServiceProvider 2048
        $pubXml = $rsa.ToXmlString($false)
        $jsonPath = Join-Path $secTmp "checksums.json"
        $sigPath = Join-Path $secTmp "checksums.json.sig"
        $manifestJson = '{"schema_version":1,"repos":{"YuuLuo/spire-advisor":{"latest":"v1.7.4","releases":{"v1.7.4":{"assets":{"SpireAdvisor-v1.7.4-STS2-v0.114.0.zip":{"sha256":"' + ("a" * 64) + '","url":"https://github.com/YuuLuo/spire-advisor/releases/download/v1.7.4/SpireAdvisor-v1.7.4-STS2-v0.114.0.zip"}}}}}}}'
        [System.IO.File]::WriteAllText($jsonPath, $manifestJson, [System.Text.Encoding]::UTF8)
        $oid = [System.Security.Cryptography.CryptoConfig]::MapNameToOID("SHA256")
        $sigBytes = $rsa.SignData([System.IO.File]::ReadAllBytes($jsonPath), $oid)
        [System.IO.File]::WriteAllBytes($sigPath, $sigBytes)
        Assert-True (Test-ChecksumsSignature -json_path $jsonPath -sig_path $sigPath -pub_key_xml $pubXml) "Valid signature verified"

        $parsedManifest = $manifestJson | ConvertFrom-Json
        $rel = Convert-ManifestToRelease -manifest $parsedManifest -repo "YuuLuo/spire-advisor" -tag "latest"
        Assert-True ($rel.tag_name -eq "v1.7.4" -and $rel.assets[0].sha256 -eq ("a" * 64)) "Manifest release conversion succeeded"

        [System.IO.File]::WriteAllText($jsonPath, $manifestJson.Replace("v1.7.4", "v9.9.9"), [System.Text.Encoding]::UTF8)
        Assert-True (-not (Test-ChecksumsSignature -json_path $jsonPath -sig_path $sigPath -pub_key_xml $pubXml)) "Tampered checksums.json rejected"
    }

    # Verify auto-elevation removed and Resolve-SafeCacheDir returns valid directory
    $elevAst = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Invoke-ElevatedRelaunch' }, $false)
    Assert-True ($null -eq $elevAst) "Invoke-ElevatedRelaunch must be removed"
    $reparseAst = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Test-IsReparsePoint' }, $false)
    $cacheAst = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Resolve-SafeCacheDir' }, $false)
    Assert-True ($null -ne $reparseAst -and $null -ne $cacheAst) "Found Resolve-SafeCacheDir AST"
    $safeCache = & {
        $ErrorActionPreference = "Stop"
        Invoke-Expression $reparseAst.Extent.Text
        Invoke-Expression $cacheAst.Extent.Text
        Resolve-SafeCacheDir -fallback_work_dir $secTmp
    }
    Assert-True (Test-Path -LiteralPath $safeCache) "Resolve-SafeCacheDir created valid cache directory"

    # Test 11: Safe ZIP extraction rejects Zip Slip and symlink entries
    Write-Host "[Test 11] Safe ZIP extraction (Zip Slip & symlink rejection)..."
    $zipAst = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Expand-ZipSafely' }, $false)
    Assert-True ($null -ne $zipAst) "Found Expand-ZipSafely AST"
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $evilSlipZip = Join-Path $tmpRoot "evil_slip.zip"
    $zf = [System.IO.Compression.ZipFile]::Open($evilSlipZip, [System.IO.Compression.ZipArchiveMode]::Create)
    try {
        $e = $zf.CreateEntry("../escape.txt")
        $sw = New-Object System.IO.StreamWriter($e.Open())
        $sw.Write("evil")
        $sw.Dispose()
    } finally { $zf.Dispose() }
    $evilLinkZip = Join-Path $tmpRoot "evil_link.zip"
    $zf2 = [System.IO.Compression.ZipFile]::Open($evilLinkZip, [System.IO.Compression.ZipArchiveMode]::Create)
    try {
        $e2 = $zf2.CreateEntry("link.txt")
        $e2.ExternalAttributes = (0xA1FF -shl 16)
        $sw2 = New-Object System.IO.StreamWriter($e2.Open())
        $sw2.Write("/etc/passwd")
        $sw2.Dispose()
    } finally { $zf2.Dispose() }
    & {
        $ErrorActionPreference = "Stop"
        Invoke-Expression $zipAst.Extent.Text
        $slipThrew = $false
        try { Expand-ZipSafely -zip_path $evilSlipZip -dest_dir (Join-Path $tmpRoot "out_slip") } catch { $slipThrew = $true }
        Assert-True $slipThrew "Zip Slip entry must be rejected"
        $linkThrew = $false
        try { Expand-ZipSafely -zip_path $evilLinkZip -dest_dir (Join-Path $tmpRoot "out_link") } catch { $linkThrew = $true }
        Assert-True $linkThrew "Symlink entry in zip must be rejected"
    }

    # Test 12: Paths with [brackets] and canonical same-dir move protection
    Write-Host "[Test 12] Bracket paths (-LiteralPath) & canonical same-dir move protection..."
    $bracketGame = Join-Path $tmpRoot "Game[Test]\STS2"
    $bracketModels = Join-Path $tmpRoot "Models[Test]\models"
    [void][System.IO.Directory]::CreateDirectory($bracketGame)
    [System.IO.File]::WriteAllText((Join-Path $bracketGame "release_info.json"), '{"version":"v0.114.0","commit":"a7b9a9c0"}')
    & $installer -gamedir $bracketGame -modelsdir $bracketModels -localadvisorzip $advZip -localweightspath $wZip -lang en -yes
    Assert-True (Test-Path -LiteralPath (Join-Path $bracketGame "mods\SpireAdvisor\SpireAdvisor.dll")) "Mod installed in [bracket] game path"
    Assert-True (Test-Path -LiteralPath (Join-Path $bracketModels "IRONCLAD-test.pt")) "Weights installed in [bracket] models path"

    $sameViaDotDot = Join-Path $bracketModels "..\models"
    & {
        $ErrorActionPreference = "Stop"
        function T($k, $a = @()) { return $k }
        function Write-Ok($m) {}
        function Write-Warn($m) {}
        Invoke-Expression $assertWritableAst.Extent.Text
        Invoke-Expression $moveFnAst.Extent.Text
        Move-ModelsDirectory -source_dir $bracketModels -target_dir $sameViaDotDot
    }
    Assert-True (Test-Path -LiteralPath (Join-Path $bracketModels "IRONCLAD-test.pt")) "Same-dir move via .. must preserve .pt files"

    # Test 13: Locked DLL fails safely without destroying SpireAdvisor.config.json
    Write-Host "[Test 13] Locked DLL rejection preserves config..."
    $lockCfgPath = Join-Path $bracketGame "mods\SpireAdvisor\SpireAdvisor.config.json"
    [System.IO.File]::WriteAllText($lockCfgPath, '{"keep_me":true}')
    $lockDllPath = Join-Path $bracketGame "mods\SpireAdvisor\SpireAdvisor.dll"
    $lockStream = [System.IO.File]::Open($lockDllPath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
    $lockFailed = $false
    try {
        & $installer -gamedir $bracketGame -modelsdir $bracketModels -localadvisorzip $advZip -roles none -force -lang en -yes
    } catch {
        $lockFailed = $true
    } finally {
        $lockStream.Dispose()
    }
    Assert-True $lockFailed "Force reinstall must fail when SpireAdvisor.dll is locked"
    Assert-True (Test-Path -LiteralPath $lockCfgPath) "SpireAdvisor.config.json must survive locked DLL error"
    Assert-True ((Get-Content -LiteralPath $lockCfgPath -Raw) -match 'keep_me') "SpireAdvisor.config.json content must remain intact"

    # Test 14: Version mismatch double-confirmation & no hardcoded v0.114.0 fallback
    Write-Host "[Test 14] Version mismatch double confirmation & empty expected version..."
    $assertVerAst = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Assert-GameVersion' }, $false)
    Assert-True ($null -ne $assertVerAst) "Found Assert-GameVersion AST"
    $runAssertVer = {
        param([string]$expectedVer, [string[]]$inputs)
        & {
            $ErrorActionPreference = "Stop"
            $skipversioncheck = $false
            $yes = $false
            $script:verEvents = @()
            function T($k, $a = @()) { return $k }
            function Write-Ok($m) { $script:verEvents += "OK:$m" }
            function Write-Warn($m) { $script:verEvents += "WARN:$m" }
            function Write-Host($m) { $script:verEvents += "HOST:$m" }
            function Read-Host($prompt) {
                $script:verEvents += "PROMPT:$prompt"
                $val = if ($script:readIdx -lt $inputs.Count) { $inputs[$script:readIdx] } else { "" }
                $script:readIdx++
                return $val
            }
            $script:readIdx = 0
            Invoke-Expression $assertVerAst.Extent.Text
            $ok = Assert-GameVersion -game_root $gameDir -expected_version $expectedVer
            return [pscustomobject]@{ Ok = $ok; Events = $script:verEvents }
        }
    }
    Set-Content -Path (Join-Path $gameDir "release_info.json") -Value '{"version":"v0.115.0","commit":"newcommit"}'
    $rSkip = & $runAssertVer $null @()
    Assert-True $rSkip.Ok "Empty expected version skips auto check"
    Assert-True (($rSkip.Events -join "`n") -match 'WARN:version_unknown_skip') "Empty expected version emits warning"

    $rCancel1 = & $runAssertVer "v0.114.0" @("")
    Assert-True (-not $rCancel1.Ok) "Default Enter on first prompt cancels installation"
    Assert-True (($rCancel1.Events -join "`n") -match 'WARN:version_mismatch_title') "First mismatch prompt shows mismatch warning"
    Assert-True (($rCancel1.Events -join "`n") -notmatch 'WARN:version_mismatch_risk') "Cancelling first prompt does not show risk confirmation"

    $rCancel2 = & $runAssertVer "v0.114.0" @("2", "1")
    Assert-True (-not $rCancel2.Ok) "Choosing 2 then 1 cancels installation"
    Assert-True (($rCancel2.Events -join "`n") -match 'WARN:version_mismatch_risk') "Choosing 2 shows risk warning before second confirmation"

    $rConfirm = & $runAssertVer "v0.114.0" @("2", "2")
    Assert-True $rConfirm.Ok "Choosing 2 then 2 proceeds with installation"
    Assert-True (($rConfirm.Events -join "`n") -match 'WARN:version_mismatch_confirmed') "Confirmed override logs warning"

    $customZip = Join-Path $tmpRoot "SpireAdvisor-custom.zip"
    Copy-Item -LiteralPath $advZip -Destination $customZip
    $customGame = Join-Path $tmpRoot "CustomVerGame"
    New-Item -ItemType Directory -Force -Path $customGame | Out-Null
    Set-Content -Path (Join-Path $customGame "release_info.json") -Value '{"version":"v0.115.0","commit":"newcommit"}'
    & $installer -gamedir $customGame -modelsdir $modelsDir -localadvisorzip $customZip -roles none -lang en -yes
    Assert-True (Test-Path -LiteralPath (Join-Path $customGame "mods\SpireAdvisor\SpireAdvisor.dll")) "Unversioned zip installs on v0.115.0 without hardcoded v0.114.0 check"

    # Test 15: Local artifact auto-detection next to script
    Write-Host "[Test 15] Local artifact auto-detection..."
    $scanFnNames = @('Resolve-LocalScanDir', 'Get-ZipArtifactKind', 'Find-LocalArtifacts', 'Select-LocalArtifactsInteractive')
    $scanAsts = @{}
    foreach ($fn in $scanFnNames) {
        $node = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $fn }, $false)
        Assert-True ($null -ne $node) "Found $fn AST"
        $scanAsts[$fn] = $node.Extent.Text
    }
    $scanDir = Join-Path $tmpRoot "LocalScan"
    New-Item -ItemType Directory -Force -Path $scanDir | Out-Null
    $unrelatedSrc = Join-Path $tmpRoot "unrelated_src"
    New-Item -ItemType Directory -Force -Path $unrelatedSrc | Out-Null
    Set-Content -Path (Join-Path $unrelatedSrc "readme.txt") -Value "not a mod"
    $unrelatedZip = Join-Path $scanDir "unrelated.zip"
    Compress-Archive -Path (Join-Path $unrelatedSrc "*") -DestinationPath $unrelatedZip -Force
    Copy-Item -LiteralPath $advZip -Destination (Join-Path $scanDir "my_mod.zip")
    Copy-Item -LiteralPath $wZip -Destination (Join-Path $scanDir "my_weights.zip")

    & {
        $ErrorActionPreference = "Stop"
        function T($k, $a = @()) { return $k }
        function Write-Step($m) {}
        function Write-Ok($m) {}
        function Write-Warn($m) {}
        function Write-Host($m) {}
        foreach ($txt in $scanAsts.Values) { Invoke-Expression $txt }

        Assert-True ((Resolve-LocalScanDir -script_root "" -temp_root $tmpRoot -cwd_path $scanDir) -eq "") "Empty script_root returns empty scan dir"
        $fakeTempScript = Join-Path $tmpRoot "bootstrap"
        Assert-True ((Resolve-LocalScanDir -script_root $fakeTempScript -temp_root $tmpRoot -cwd_path $scanDir) -eq $scanDir) "Script inside TEMP falls back to cwd"
        Assert-True ((Resolve-LocalScanDir -script_root $scanDir -temp_root (Join-Path $tmpRoot "other_temp") -cwd_path "C:\Other") -eq $scanDir) "Normal script_root is scanned directly"

        Assert-True ((Get-ZipArtifactKind -zip_path $unrelatedZip) -eq "other") "Unrelated zip classified as other"
        Assert-True ((Get-ZipArtifactKind -zip_path (Join-Path $scanDir "my_mod.zip")) -eq "mod") "Mod zip classified as mod"
        Assert-True ((Get-ZipArtifactKind -zip_path (Join-Path $scanDir "my_weights.zip")) -eq "weights") "Weights zip classified as weights"

        $foundZips = Find-LocalArtifacts -scan_dir $scanDir -need_mod $true -need_weights $true
        Assert-True ($foundZips.ModLabel -eq "my_mod.zip") "Found renamed mod zip without filename regex"
        Assert-True ($foundZips.WeightsLabel -eq "my_weights.zip") "Found weights zip when no loose .pt present"

        # Loose .pt file takes priority over weights zip
        Set-Content -Path (Join-Path $scanDir "IRONCLAD-local.pt") -Value "pt"
        $foundPt = Find-LocalArtifacts -scan_dir $scanDir -need_mod $true -need_weights $true
        Assert-True ($foundPt.WeightsPath -eq $scanDir) "Loose .pt returns scan directory as WeightsPath"

        function Read-Host($p) { return "" }
        $chosenDefault = Select-LocalArtifactsInteractive -scan_dir $scanDir -need_mod $true -need_weights $true
        Assert-True ($null -ne $chosenDefault -and $chosenDefault.ModLabel -eq "my_mod.zip") "Default Enter selects local files"

        function Read-Host($p) { return "2" }
        $chosenRemote = Select-LocalArtifactsInteractive -scan_dir $scanDir -need_mod $true -need_weights $true
        Assert-True ($null -eq $chosenRemote) "Option 2 declines local files for remote download"
    }

    Write-Host ""
    Write-Host "ALL SMOKE TESTS PASSED!" -ForegroundColor Green
} finally {
    $env:LOCALAPPDATA = $origLocalAppData
    if (Test-Path $tmpRoot) {
        Remove-Item -Recurse -Force -ErrorAction SilentlyContinue $tmpRoot
    }
}
