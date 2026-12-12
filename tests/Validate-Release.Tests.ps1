$ErrorActionPreference = 'Stop'

. (Join-Path (Split-Path -Parent $PSScriptRoot) 'build/Invoke-NestedPwsh.ps1')

$scriptPath = Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts/Validate-Release.ps1'
$temporaryRoot = Join-Path ([IO.Path]::GetTempPath()) "ai-tool-contract-release-tests-$([Guid]::NewGuid().ToString('N'))"
$packageDirectory = Join-Path $temporaryRoot 'artifacts/package-gate'
$projectPath = Join-Path $temporaryRoot 'src/KeelMatrix.AiToolContract/KeelMatrix.AiToolContract.csproj'

function Write-Package([string] $Extension, [string] $Id = 'KeelMatrix.AiToolContract', [string] $Version = '0.1.0', [string] $FileVersion = '0.1.0') {
    $path = Join-Path $packageDirectory "KeelMatrix.AiToolContract.$FileVersion.$Extension"
    if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path }
    $archive = [IO.Compression.ZipFile]::Open($path, [IO.Compression.ZipArchiveMode]::Create)
    try {
        $entry = $archive.CreateEntry('KeelMatrix.AiToolContract.nuspec')
        $writer = [IO.StreamWriter]::new($entry.Open())
        try { $writer.Write("<package><metadata><id>$Id</id><version>$Version</version></metadata></package>") }
        finally { $writer.Dispose() }
    }
    finally { $archive.Dispose() }
}

function Assert-Condition([bool] $Condition, [string] $Message) {
    if (-not $Condition) {
        throw "Release validator test failed: $Message"
    }
}

function Invoke-Validator([hashtable] $Parameters, [switch] $ExpectRejection) {
    $failed = $false
    try {
        & $scriptPath @Parameters | Out-Host
    }
    catch {
        if ($ExpectRejection -and $_.Exception.Message -notlike 'Release validation failed:*') { throw }
        $failed = $true
    }
    return $failed
}

New-Item -ItemType Directory -Path $packageDirectory -Force | Out-Null
New-Item -ItemType Directory -Path (Split-Path -Parent $projectPath) -Force | Out-Null
Set-Content -LiteralPath $projectPath -Value '<Project><PropertyGroup><PackageId>KeelMatrix.AiToolContract</PackageId><Version>0.1.0</Version></PropertyGroup></Project>'
Write-Package 'nupkg'
Write-Package 'snupkg'

try {
    Set-Content -LiteralPath (Join-Path $temporaryRoot 'CHANGELOG.md') -Value @'
# Changelog

## [Unreleased]

No unreleased changes.

## [0.1.0] - 2026-09-26

### Added

- Provides deterministic tool contract verification.
'@

    Assert-Condition (Invoke-Validator @{ Version = '0.1.0'; Tag = 'v0.1.1'; RepositoryRoot = $temporaryRoot; PackageDirectory = $packageDirectory }) 'A mismatched tag was accepted.'
    Assert-Condition (-not (Invoke-Validator @{ Version = '0.1.0'; Tag = 'v0.1.0'; RepositoryRoot = $temporaryRoot; PackageDirectory = $packageDirectory; RequireFinalizedChangelog = $true })) 'A finalized changelog was rejected.'
    $finalizedChangelog = Get-Content -LiteralPath (Join-Path $temporaryRoot 'CHANGELOG.md') -Raw

    foreach ($extension in @('nupkg', 'snupkg')) {
        foreach ($identity in @(
                @{ Id = 'KeelMatrix.AiToolContract'; Version = '0.1.1' },
                @{ Id = 'KeelMatrix.AiToolContract'; Version = '0.1.0-rc.1' },
                @{ Id = 'Other.Package'; Version = '0.1.0' })) {
            Write-Package $extension @identity
            Assert-Condition (Invoke-Validator @{ Version = '0.1.0'; Tag = 'v0.1.0'; RepositoryRoot = $temporaryRoot; PackageDirectory = $packageDirectory; RequireFinalizedChangelog = $true }) "A mismatched embedded $extension identity was accepted."
        }
        Set-Content -LiteralPath (Join-Path $packageDirectory "KeelMatrix.AiToolContract.0.1.0.$extension") -Value 'not a package'
        Assert-Condition (Invoke-Validator @{ Version = '0.1.0'; Tag = 'v0.1.0'; RepositoryRoot = $temporaryRoot; PackageDirectory = $packageDirectory }) "An invalid $extension archive was accepted."
        Write-Package $extension

        foreach ($invalidMetadata in @(
                '<id>Other.Package</id><id>KeelMatrix.AiToolContract</id><version>0.1.0</version>',
                '<id>KeelMatrix.AiToolContract</id><version>0.1.1</version><version>0.1.0</version>',
                '<id>KeelMatrix.AiToolContract</id>',
                '<version>0.1.0</version>')) {
            $archive = [IO.Compression.ZipFile]::Open((Join-Path $packageDirectory "KeelMatrix.AiToolContract.0.1.0.$extension"), [IO.Compression.ZipArchiveMode]::Update)
            try {
                $archive.GetEntry('KeelMatrix.AiToolContract.nuspec').Delete()
                $writer = [IO.StreamWriter]::new($archive.CreateEntry('KeelMatrix.AiToolContract.nuspec').Open())
                try { $writer.Write("<package><metadata>$invalidMetadata</metadata></package>") }
                finally { $writer.Dispose() }
            }
            finally { $archive.Dispose() }
            Assert-Condition (Invoke-Validator @{ Version = '0.1.0'; Tag = 'v0.1.0'; RepositoryRoot = $temporaryRoot; PackageDirectory = $packageDirectory }) "Ambiguous or missing $extension identity metadata was accepted."
        }
        Write-Package $extension
    }

    foreach ($configuredVersion in @('0.1.1', '0.1.0-rc.1')) {
        Set-Content -LiteralPath $projectPath -Value "<Project><PropertyGroup><PackageId>KeelMatrix.AiToolContract</PackageId><Version>$configuredVersion</Version></PropertyGroup></Project>"
        Assert-Condition (Invoke-Validator @{ Version = '0.1.0'; Tag = 'v0.1.0'; RepositoryRoot = $temporaryRoot; PackageDirectory = $packageDirectory; RequireFinalizedChangelog = $true }) 'A mismatched project version was accepted.'
    }
    Set-Content -LiteralPath $projectPath -Value '<Project><PropertyGroup><PackageId>KeelMatrix.AiToolContract</PackageId><Version>0.1.0</Version></PropertyGroup></Project>'

    foreach ($invalidChangelog in @(
            "# Changelog`n`n## [Unreleased]`n`n### 0.1.0`n`n- Provides tool contracts.",
            $finalizedChangelog.Replace('[0.1.0]', '[0.1.1]'),
            $finalizedChangelog.Replace('[0.1.0] - 2026-09-26', '[0.1.0] - Planned'),
            $finalizedChangelog.Replace('2026-09-26', '2026-02-30'),
            $finalizedChangelog.Replace('2026-09-26', '2999-01-01'),
            $finalizedChangelog.Replace('### Added', '### Fixed'))) {
        Set-Content -LiteralPath (Join-Path $temporaryRoot 'CHANGELOG.md') -Value $invalidChangelog
        Assert-Condition (Invoke-Validator @{ Version = '0.1.0'; Tag = 'v0.1.0'; RepositoryRoot = $temporaryRoot; PackageDirectory = $packageDirectory; RequireFinalizedChangelog = $true }) 'An unfinalized or mismatched changelog was accepted.'
    }
    Set-Content -LiteralPath (Join-Path $temporaryRoot 'CHANGELOG.md') -Value $finalizedChangelog

    $markers = @(
        'Planned',
        'Unreleased',
        'not yet published',
        'TBD',
        'now',
        'no longer',
        'previously',
        'formerly',
        'used to',
        'fixed',
        'fixes',
        'corrected',
        'resolved',
        'addressed',
        'this removes',
        'this fixes',
        'changed from'
    )
    foreach ($marker in $markers) {
        Set-Content -LiteralPath (Join-Path $temporaryRoot 'CHANGELOG.md') -Value @"
# Changelog

## [0.1.0] - 2026-09-26

### Added

- $marker the initial package contract.
"@
        Assert-Condition (Invoke-Validator @{ Version = '0.1.0'; Tag = 'v0.1.0'; RepositoryRoot = $temporaryRoot; PackageDirectory = $packageDirectory; RequireFinalizedChangelog = $true }) "Remediation marker '$marker' was accepted."
    }

    Set-Content -LiteralPath (Join-Path $temporaryRoot 'CHANGELOG.md') -Value @'
# Changelog

## [0.1.0] - 2026-09-26

### Added

- Planned initial release.
'@
    Assert-Condition (Invoke-Validator @{ Version = '0.1.0'; Tag = 'v0.1.0'; RepositoryRoot = $temporaryRoot; PackageDirectory = $packageDirectory; RequireFinalizedChangelog = $true }) 'Pre-release changelog wording was accepted.'

    Set-Content -LiteralPath (Join-Path $temporaryRoot 'CHANGELOG.md') -Value @'
# Changelog

## [0.1.0] - 2026-09-26

### Added

- Provides deterministic tool contract verification.
'@
    Assert-Condition (-not (Invoke-Validator @{ Version = '0.1.0'; Tag = 'v0.1.0'; RepositoryRoot = $temporaryRoot; PackageDirectory = $packageDirectory; RequireFinalizedChangelog = $true })) 'A valid consumer-facing first-release entry was rejected.'

    $packageGatePath = Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts/Verify-Package.ps1'
    $packageGate = Get-Content -LiteralPath $packageGatePath -Raw
    $shippingProjectPath = Join-Path (Split-Path -Parent $PSScriptRoot) 'src/KeelMatrix.AiToolContract/KeelMatrix.AiToolContract.csproj'
    $project = Get-Content -LiteralPath $shippingProjectPath -Raw
    Assert-Condition ($project -match '<GenerateDocumentationFile>true</GenerateDocumentationFile>') 'The shipping project does not enable XML documentation generation.'
    Assert-Condition ($packageGate -match 'lib/net8\.0/KeelMatrix\.AiToolContract\.xml' -and $packageGate -match 'lib/netstandard2\.0/KeelMatrix\.AiToolContract\.xml') 'The package gate does not require XML documentation for both target frameworks.'
    Assert-Condition ($packageGate -match 'MISSING_PACKAGE_ICON') 'The package gate does not fail closed for a missing icon.'
    Assert-Condition ($packageGate -match 'Get-PngDimension' -and $packageGate -match '512') 'The package gate does not validate icon dimensions.'
    Assert-Condition ($packageGate -match 'nuspec icon metadata' -and $packageGate -match 'byte-identical') 'The package gate does not validate icon metadata and byte identity.'

    $releaseWorkflowPath = Join-Path (Split-Path -Parent $PSScriptRoot) '.github/workflows/release.yml'
    $releaseWorkflow = Get-Content -LiteralPath $releaseWorkflowPath -Raw
    $validationStep = [regex]::Match($releaseWorkflow, '(?ms)^      - name: Validate release contract\r?\n(?<body>.*?)(?=^      - name:|\z)')
    Assert-Condition $validationStep.Success 'The release workflow has no release validation step.'
    $validationBody = $validationStep.Groups['body'].Value
    Assert-Condition ($validationBody -match 'Validate-Release\.ps1.*-RequireFinalizedChangelog' -and $validationBody -notmatch '(?m)^\s*(if|continue-on-error):') 'The finalized release contract can be skipped or ignored.'
    Assert-Condition ($validationStep.Index -lt $releaseWorkflow.IndexOf('      - name: Authenticate to NuGet.org') -and $validationStep.Index -lt $releaseWorkflow.IndexOf('      - name: Push package to NuGet.org')) 'Release validation must precede authentication and publication.'

    $validationCommand = [regex]::Match($validationBody, '(?m)^\s*run:\s*(?<command>[^\r\n]+)').Groups['command'].Value
    New-Item -ItemType Directory -Path (Join-Path $temporaryRoot 'scripts') -Force | Out-Null
    Copy-Item -LiteralPath $scriptPath -Destination (Join-Path $temporaryRoot 'scripts/Validate-Release.ps1')
    $workflowProbe = Join-Path $temporaryRoot 'release-step.ps1'
    Set-Content -LiteralPath $workflowProbe -Value @'
$ErrorActionPreference = 'Stop'
$env:RELEASE_VERSION = $args[0]
$env:RELEASE_TAG = $args[1]
Set-Location -LiteralPath $PSScriptRoot
'@
    Add-Content -LiteralPath $workflowProbe -Value $validationCommand
    Add-Content -LiteralPath $workflowProbe -Value "Write-Output 'PUBLICATION_REACHED'"

    function Test-ReleaseCase([string] $Name, [string] $Changelog, [string] $Version = '0.1.1',
        [string] $Tag = "v$Version", [switch] $Valid, [switch] $Workflow) {
        Set-Content -LiteralPath (Join-Path $temporaryRoot 'CHANGELOG.md') -Value $Changelog
        $failed = Invoke-Validator @{
            Version = $Version
            Tag = $Tag
            RepositoryRoot = $temporaryRoot
            PackageDirectory = $packageDirectory
            RequireFinalizedChangelog = $true
        } -ExpectRejection:(!$Valid)
        Assert-Condition ($failed -ne $Valid.IsPresent) "Unexpected validation result for '$Name' (failed: $failed)."
        if (-not $Workflow) { return }

        $probeOutput = @(Invoke-NestedPwsh -ArgumentList @('-NoProfile', '-NonInteractive', '-File', $workflowProbe, $Version, $Tag) 2>&1)
        $probeExitCode = $LASTEXITCODE
        if ($Valid) {
            Assert-Condition ($probeExitCode -eq 0 -and $probeOutput -contains 'PUBLICATION_REACHED') "The workflow rejected '$Name'."
        }
        else {
            Assert-Condition ($probeExitCode -ne 0 -and $probeOutput -notcontains 'PUBLICATION_REACHED') "The workflow did not stop publication for '$Name'."
        }
        Write-Output "Workflow validation '$Name' exited $probeExitCode."
    }

    Test-ReleaseCase 'first release' $finalizedChangelog -Version 0.1.0 -Valid -Workflow
    Test-ReleaseCase 'planned' $finalizedChangelog.Replace('Provides', 'Planned') -Version 0.1.0 -Workflow
    Test-ReleaseCase 'empty first release' "## [0.1.0] - 2026-09-26`n`n### Added" -Version 0.1.0
    Test-ReleaseCase 'first release placeholder' $finalizedChangelog.Replace('Provides deterministic tool contract verification.', '_None._') -Version 0.1.0 -Workflow
    Test-ReleaseCase 'first release on hold' "$finalizedChangelog`n- DO NOT RELEASE." -Version 0.1.0 -Workflow
    $initialFix = $finalizedChangelog.Replace('Provides', 'Fixed')
    Test-ReleaseCase 'later version does not make the first release a patch' "## [0.1.1] - 2026-11-08`n`n$initialFix" -Version 0.1.0
    Test-ReleaseCase 'invalid prior date' "$initialFix`n`n## [0.0.1] - 2026-02-30" -Version 0.1.0
    Write-Package 'nupkg' -Version '0.1.1'
    Test-ReleaseCase 'package mismatch' $finalizedChangelog -Version 0.1.0 -Workflow

    # Use matching project and archive identities for every patch changelog case.
    Set-Content -LiteralPath $projectPath -Value '<Project><PropertyGroup><PackageId>KeelMatrix.AiToolContract</PackageId><Version>0.1.1</Version></PropertyGroup></Project>'
    foreach ($extension in @('nupkg', 'snupkg')) {
        Remove-Item -LiteralPath (Join-Path $packageDirectory "KeelMatrix.AiToolContract.0.1.0.$extension")
        Write-Package $extension -Version '0.1.1' -FileVersion '0.1.1'
    }
    $heading = '## [0.1.1] - 2026-11-09'
    $changed = "### Changed`n`n- Both targets now require System.Text.Json 10.0.16 or later."
    $fixed = "### Fixed`n`n- Fixed the dependency floor for both targets."
    $history = $finalizedChangelog.Substring($finalizedChangelog.IndexOf('## [0.1.0]'))
    $patch = "$heading`n`n$changed"
    Test-ReleaseCase 'changed' "$patch`n`n$history" -Valid -Workflow
    Test-ReleaseCase 'fixed' "$heading`n`n$fixed`n`n$history" -Valid -Workflow
    Test-ReleaseCase 'tag mismatch' "$patch`n`n$history" -Tag v0.1.0 -Workflow
    Test-ReleaseCase 'duplicate' "$patch`n`n$patch`n`n$history" -Workflow
    foreach ($token in @('**[0.1.1]**', '_[0.1.1]_', '`0.1.1`', '[**0.1.1**]', '[v`0.1.1`]', '[0.1.1](release)')) {
        $conflict = "## $token - Draft`n`n$fixed"
        Test-ReleaseCase "formatted target before ($token)" "$conflict`n`n$patch`n`n$history" -Workflow
        Test-ReleaseCase "formatted target after ($token)" "$patch`n`n$conflict`n`n$history" -Workflow
    }
    Test-ReleaseCase 'formatted adjacent version' "## **[0.1.10]** - Draft`n`n$patch`n`n$history" -Valid -Workflow
    Test-ReleaseCase 'formatted version alone' "$($patch.Replace('[0.1.1]', '**[0.1.1]**'))`n`n$history"
    Test-ReleaseCase 'formatted nested version' "$patch`n`n### _[0.1.2]_`n`n- Another change.`n`n$history"
    foreach ($suffix in @('Planned', 'Draft', '2026-11-08', '2026-02-30', '')) {
        $conflict = "## [0.1.1] - $suffix`n`n$fixed"
        Test-ReleaseCase "conflict before ($suffix)" "$conflict`n`n$patch`n`n$history" -Workflow:($suffix -eq 'Planned')
        Test-ReleaseCase "conflict after ($suffix)" "$patch`n`n$conflict`n`n$history" -Workflow:($suffix -eq 'Planned')
    }
    Test-ReleaseCase 'empty' "$heading`n`n$history" -Workflow
    Test-ReleaseCase 'category only' "$heading`n`n### Changed`n`n$history" -Workflow
    Test-ReleaseCase 'notes in Unreleased' "## [Unreleased]`n`n$changed`n`n$heading`n`n$history" -Workflow
    Test-ReleaseCase 'empty category after a note' "$patch`n`n### Fixed`n`n$history"
    Test-ReleaseCase 'empty category before a note' "$heading`n`n### Added`n`n$fixed`n`n$history"
    foreach ($empty in @('_No changes._', '_None._', '_N/A_', '**No changes.**', '`None.`', '[N/A](details)',
            'Placeholder.', '&nbsp;', '<br>', '<span title="example"></span>', "No`n  changes.")) {
        Test-ReleaseCase "empty bullet ($empty)" "$heading`n`n### Fixed`n`n- $empty`n`n$history" -Workflow
    }
    Test-ReleaseCase 'placeholder before a note' "$heading`n`n### Changed`n- _N/A_`n`n$fixed`n`n$history" -Workflow
    Test-ReleaseCase 'placeholder after a note' "$patch`n`n### Fixed`n- _None._`n`n$history" -Workflow
    Test-ReleaseCase 'emphasized fix' "$heading`n`n### Fixed`n* _Fixed_ JSON handling.`n`n$history" -Valid -Workflow
    foreach ($body in @('- ', '- ...', '- None.', '- N/A', '- No changes.', '<!-- - Example change. -->',
            "~~~text`n- Example change.`n~~~", '#### Example', '[0.1.1]: https://example.org/',
            "## Other`n`n$changed", "  ## [0.1.10] - 2026-11-10`n`n$fixed", "# Appendix`n`n$fixed")) {
        Test-ReleaseCase "no notes in target ($body)" "$heading`n`n### Changed`n`n$body`n`n$history"
    }
    $multiple = "## [Unreleased]`n`n$patch`n`n$fixed`n`n$history"
    Test-ReleaseCase 'two categories with CRLF' ($multiple -replace '\r?\n', "`r`n") -Valid -Workflow
    Test-ReleaseCase 'spaces on blank lines' ($multiple -replace '\n\n', "`n  `n") -Valid
    Test-ReleaseCase 'target last with another version sharing the prefix' "$history`n`n## [0.1.10] - Planned`n`n$patch" -Valid
    Test-ReleaseCase 'draft text' "$heading`n`n### Changed`n`n- Draft. Not released.`n`n$history" -Workflow
    Test-ReleaseCase 'pending after a valid note' "$patch`n- Pending release.`n`n$history" -Workflow
    Test-ReleaseCase 'draft before a valid note' "$heading`n`n### Changed`n- Draft.`n- Updated both targets.`n`n$history" -Workflow
    Test-ReleaseCase 'hold alone' "$heading`n`n### Fixed`n- DO NOT RELEASE.`n`n$history" -Workflow
    Test-ReleaseCase 'hold before a note' "$heading`n`n### Fixed`n- **DO NOT RELEASE**`n- Fixed a defect.`n`n$history" -Workflow
    Test-ReleaseCase 'hold after a note' "$patch`n`nDO NOT RELEASE.`n`n$history" -Workflow
    foreach ($hold in @('DO NOT RELEASE', "Do not`n  release", "_Do_`r`n  **not** release", 'DO&nbsp;NOT<br>RELEASE',
            'Status: Not ready for release', 'Status: Not for publication', '_Draft._')) {
        Test-ReleaseCase "hold with valid notes ($hold)" "$patch`n- $hold.`n`n$history" -Workflow
    }
    Test-ReleaseCase 'hold in a different release' "$patch`n`n## [0.1.2] - Planned`n- DO NOT RELEASE.`n`n$history" -Valid
    foreach ($status in @('Unreleased', 'Planned', 'Unpublished', 'Not yet published', 'Not released',
            "Not`n  yet released", 'To be released', 'Upcoming', 'Pre-release', 'TBD', 'TODO', 'Work in progress')) {
        Test-ReleaseCase "draft status ($status)" "$patch`n- $status.`n`n$history"
    }
    foreach ($date in @('2026-02-30', '2026-1-1', '2026-11-09 - Draft', [DateTime]::UtcNow.AddDays(1).ToString('yyyy-MM-dd'))) {
        Test-ReleaseCase "bad date ($date)" "$($patch.Replace('2026-11-09', $date))`n`n$history"
    }
    Test-ReleaseCase 'unrelated draft' "## [Unreleased]`n`n- Pending additions.`n`n$patch`n`n$history" -Valid
    foreach ($alias in @('  ## [0.1.1]', "##`t[0.1.1]", '## [v0.1.1]', '## 0.1.1', '### [0.1.1]')) {
        Test-ReleaseCase "ambiguous before ($alias)" "## [Unreleased]`n`n$alias - Draft`n`n$patch`n`n$history"
        Test-ReleaseCase "ambiguous after ($alias)" "$patch`n`n$history`n`n$alias - Draft"
    }
    Test-ReleaseCase 'notes under a nested version' "$heading`n`n### [0.1.2]`n`n- Updated both targets.`n`n$history"
    Test-ReleaseCase 'hidden target' "<!--`n$patch`n-->`n`n$history"
    Test-ReleaseCase 'code example only' "~~~md`n$patch`n~~~`n`n$history"

    $ciWorkflowPath = Join-Path (Split-Path -Parent $PSScriptRoot) '.github/workflows/ci.yml'
    $ciWorkflow = Get-Content -LiteralPath $ciWorkflowPath -Raw
    foreach ($jobName in @('build-test', 'quality', 'package', 'consumer-smoke')) {
        $jobMatch = [regex]::Match($ciWorkflow, "(?ms)^  $([regex]::Escape($jobName)):\r?\n(?<body>.*?)(?=^  \S|\z)")
        Assert-Condition $jobMatch.Success "CI job '$jobName' is missing from the workflow."
        $timeoutMatch = [regex]::Match($jobMatch.Groups['body'].Value, '(?m)^    timeout-minutes:\s*(?<minutes>\d+)\s*$')
        Assert-Condition $timeoutMatch.Success "CI job '$jobName' has no job-level timeout-minutes bound."
        Assert-Condition ([int]$timeoutMatch.Groups['minutes'].Value -gt 0) "CI job '$jobName' has a non-positive timeout-minutes bound."
    }
    Assert-Condition ($ciWorkflow -notmatch 'Verify-Package\.ps1\s+-AllowMissingIcon') 'CI allows a missing package icon.'
    Assert-Condition ($releaseWorkflow -notmatch 'Verify-Package\.ps1\s+-AllowMissingIcon') 'Release allows a missing package icon.'
    $unsafeRefLines = @($releaseWorkflow -split "`r?`n" | Where-Object {
            $_ -match '\$\{\{\s*github\.ref_name\s*\}\}' -and $_ -notmatch '^\s*RELEASE_TAG:\s*'
        })
    $maliciousRef = "v1.2.3'; Write-Output('PWNED') #"
    Assert-Condition ($unsafeRefLines.Count -eq 0) "The release workflow embeds an untrusted ref directly outside its environment boundary: $($unsafeRefLines -join ' | ')"
    Assert-Condition ($releaseWorkflow -match '(?m)^\s*RELEASE_TAG:\s*\$\{\{\s*github\.ref_name\s*\}\}\s*$') 'The release workflow does not pass the tag through an environment boundary.'
    Assert-Condition ($releaseWorkflow -match '(?m)^\s*\$tag\s*=\s*\$env:RELEASE_TAG\s*$') "The release workflow could execute a legal malicious ref such as '$maliciousRef'."
    $publishLines = @($releaseWorkflow -split "`r?`n" | Where-Object { $_ -match 'dotnet nuget push' })
    Assert-Condition ($publishLines.Count -eq 2) "The release workflow must push exactly the nupkg and snupkg artifacts, found $($publishLines.Count) push command(s)."
    Assert-Condition ($releaseWorkflow -notmatch '(?i)--skip-duplicate') 'The release workflow suppresses duplicate package failures.'
    Assert-Condition ($publishLines -match '\$nupkg' -and $publishLines -match '\$snupkg') 'The release workflow does not fail closed on both package artifact pushes.'
    $nupkgPublishLines = @($publishLines | Where-Object { $_ -match '\$nupkg' })
    $snupkgPublishLines = @($publishLines | Where-Object { $_ -match '\$snupkg' })
    Assert-Condition ($nupkgPublishLines.Count -eq 1 -and $nupkgPublishLines[0] -match '(?i)--no-symbols') 'The primary package push does not suppress implicit symbol submission.'
    Assert-Condition ($snupkgPublishLines.Count -eq 1 -and $snupkgPublishLines[0] -notmatch '\$nupkg') 'The explicit symbol push is not isolated to the symbol artifact.'
    $previousReleaseTag = $env:RELEASE_TAG
    try {
        $env:RELEASE_TAG = $maliciousRef
        $probeOutput = @(Invoke-NestedPwsh -ArgumentList @('-NoProfile', '-NonInteractive', '-Command', "`$tag = `$env:RELEASE_TAG; if (`$tag -notmatch '^v(?<version>\d+\.\d+\.\d+)$') { 'REJECTED' } else { 'ACCEPTED' }") 2>&1)
        $probeExitCode = $LASTEXITCODE
        Assert-Condition ($probeExitCode -eq 0 -and ($probeOutput -join "`n") -ceq 'REJECTED') "A malicious tag value was not rejected as data: '$maliciousRef'."
    }
    finally {
        $env:RELEASE_TAG = $previousReleaseTag
    }

    Write-Output 'RELEASE_VALIDATOR_TEST_PASS'
}
finally {
    if (Test-Path -LiteralPath $temporaryRoot) {
        Remove-Item -LiteralPath $temporaryRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}
