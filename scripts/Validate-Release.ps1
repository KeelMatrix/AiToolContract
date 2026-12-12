[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string] $Version,

    [string] $Tag,

    [string] $RepositoryRoot = (Split-Path -Parent $PSScriptRoot),

    [string] $PackageDirectory = (Join-Path (Split-Path -Parent $PSScriptRoot) 'artifacts/package-gate'),

    [switch] $RequireFinalizedChangelog
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

function Assert-Condition([bool] $Condition, [string] $Message) {
    if (-not $Condition) {
        throw "Release validation failed: $Message"
    }
}

function Get-ReleaseDate([string] $Text) {
    $date = [DateTime]::MinValue
    if ([DateTime]::TryParseExact($Text, 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture,
            [Globalization.DateTimeStyles]::None, [ref]$date)) {
        return $date
    }
}

function Get-ReleaseText([string] $Markdown) {
    if ([string]::IsNullOrWhiteSpace($Markdown)) { return '' }

    # Read the visible label of a link or formatted span, excluding tag names and attributes.
    $html = (ConvertFrom-Markdown -InputObject $Markdown).Html
    $text = $html -replace '<br\s*/?>', ' ' -replace '<(?:[^"''<>]|"[^"]*"|''[^'']*'')*>', ''
    return ([Net.WebUtility]::HtmlDecode($text) -replace '\s+', ' ').Trim()
}

function Get-VersionHeadings([string] $Changelog) {
    foreach ($heading in [regex]::Matches($Changelog, '(?m)^ {0,3}#{1,6}[ \t]+[^\n]+')) {
        $text = Get-ReleaseText $heading.Value
        if ($text -match '^(?:\[\s*)?v?(?<version>\d+\.\d+\.\d+)(?=\]|\s|$)') {
            [pscustomobject]@{ Version = $Matches.version; Index = $heading.Index }
        }
    }
}

Assert-Condition ($Version -match '^\d+\.\d+\.\d+$') "Version '$Version' is not a stable X.Y.Z version."
if ($Tag) {
    Assert-Condition ($Tag -ceq "v$Version") "Tag '$Tag' does not match version '$Version'."
}

$root = (Resolve-Path -LiteralPath $RepositoryRoot).Path
$packageRoot = (Resolve-Path -LiteralPath $PackageDirectory).Path
$packageId = 'KeelMatrix.AiToolContract'
$projectPath = Join-Path $root 'src/KeelMatrix.AiToolContract/KeelMatrix.AiToolContract.csproj'
[xml] $project = [IO.File]::ReadAllText($projectPath)
$configuredIds = @($project.SelectNodes('/Project/PropertyGroup/PackageId'))
$configuredVersions = @($project.SelectNodes('/Project/PropertyGroup/Version'))
Assert-Condition ($configuredIds.Count -eq 1 -and $configuredIds[0].InnerText -ceq $packageId) 'The configured package ID does not match the release package.'
Assert-Condition ($configuredVersions.Count -eq 1 -and $configuredVersions[0].InnerText -ceq $Version) 'The configured package version does not match the release version.'

if ($RequireFinalizedChangelog) {
    $changelogPath = Join-Path $root 'CHANGELOG.md'
    Assert-Condition (Test-Path -LiteralPath $changelogPath -PathType Leaf) 'CHANGELOG.md is missing.'

    $changelog = [IO.File]::ReadAllText($changelogPath) -replace '\r\n?', "`n"
    # Hidden comments and fenced examples supply neither headings nor release notes.
    $changelog = $changelog -replace '(?s)<!--.*?(?:-->|\z)', ''
    $changelog = $changelog -replace '(?ms)^ {0,3}(?<fence>```+|~~~+)[^\n]*\n.*?(?:^ {0,3}\k<fence>[ \t]*$|\z)', ''

    # Count target headings before checking the date. An undated second entry is a conflict too.
    $targets = @(Get-VersionHeadings $changelog | Where-Object Version -CEQ $Version)
    Assert-Condition ($targets.Count -eq 1) "CHANGELOG.md must have exactly one release heading for '$Version'."

    $target = ($changelog.Substring($targets[0].Index) -split '(?m)\n(?= {0,3}#{1,2}(?:[ \t]|$))', 2)[0]
    $datedHeading = '(?m)^## \[(?<version>\d+\.\d+\.\d+)\] - (?<date>\d{4}-\d{2}-\d{2})[ \t]*$'
    $releaseHeader = [regex]::Match($target, $datedHeading)
    Assert-Condition ($releaseHeader.Success -and $releaseHeader.Index -eq 0) "CHANGELOG.md has no finalized '$Version' release date."
    $releaseDate = Get-ReleaseDate $releaseHeader.Groups['date'].Value
    Assert-Condition ($null -ne $releaseDate) "CHANGELOG.md has an invalid release date for '$Version'."
    Assert-Condition ($releaseDate.Date -le [DateTime]::UtcNow.Date) 'CHANGELOG.md release date cannot be in the future.'

    $entry = $target.Substring($releaseHeader.Length) -replace '^(?:[ \t]*\n)+', ''
    Assert-Condition (@(Get-VersionHeadings $entry).Count -eq 0) "The '$Version' changelog entry contains a nested release heading."
    # Keep soft wraps with their bullet. Use the same text for content and entry-wide status.
    $categories = $entry -split '(?m)\n(?= {0,3}###(?:[ \t]|$))'
    $placeholder = '^[^\p{L}\p{N}]*(none|n/a|no changes|placeholder)[^\p{L}\p{N}]*$'
    $blocks = foreach ($category in $categories) {
        $hasNote = $false
        foreach ($block in $category -split '(?m)\n(?=[ \t]*$| {0,3}(?:[-*+]|#{1,6})[ \t])') {
            $text = Get-ReleaseText $block
            if ($block -match '^ {0,3}[-*+][ \t]' -and $text -match '\p{L}' -and $text -notmatch $placeholder) {
                $hasNote = $true
            }
            $text
        }
        Assert-Condition $hasNote "The '$Version' changelog entry needs release notes in each section."
    }
    $wording = ($blocks -join ' ') -replace '\s+', ' '
    $hold = '\b(do not (?:release|publish)|not (?:ready )?for (?:release|publication))\b'
    Assert-Condition ($wording -notmatch $hold) "The '$Version' changelog entry has an explicit release hold."

    $draft = '\b(planned|unreleased|unpublished|draft|pending|upcoming|pre[ -]?release|tbd|todo|wip|work in progress|' +
        'not (?:yet )?(?:published|released|final)|to be (?:published|released|determined))\b'
    Assert-Condition ($wording -notmatch $draft) "The '$Version' changelog entry is unfinished."

    $earlierReleases = @([regex]::Matches($changelog, $datedHeading) | Where-Object {
        $date = Get-ReleaseDate $_.Groups['date'].Value
        $null -ne $date -and $date -le $releaseDate -and [version]$_.Groups['version'].Value -lt [version]$Version
    })
    if ($earlierReleases.Count -eq 0) {
        $remediation = '\b(now|no longer|previously|formerly|used to|fixed|fixes|corrected|resolved|addressed|this removes|this fixes|changed from)\b'
        Assert-Condition ($wording -notmatch $remediation) "The '$Version' changelog entry contains pre-release remediation wording."
        Assert-Condition ($categories.Count -eq 1 -and $entry -cmatch '^###[ \t]+Added[ \t]*\n') "The first release entry for '$Version' must contain only an Added section."
    }
}

$expectedPackages = @(
    "KeelMatrix.AiToolContract.$Version.nupkg",
    "KeelMatrix.AiToolContract.$Version.snupkg"
)
$actualEntries = @(Get-ChildItem -LiteralPath $packageRoot -Force -Recurse | ForEach-Object {
        [IO.Path]::GetRelativePath($packageRoot, $_.FullName).Replace('\', '/')
    })
$unexpectedEntries = @($actualEntries | Where-Object { $_ -notin $expectedPackages })
Assert-Condition ($unexpectedEntries.Count -eq 0) "Unexpected files or directories in the package directory: $($unexpectedEntries -join ', ')."

$actualPackages = @(Get-ChildItem -LiteralPath $packageRoot -File | Where-Object { $_.Name -like '*.nupkg' -or $_.Name -like '*.snupkg' } | Select-Object -ExpandProperty Name)
$unexpected = @($actualPackages | Where-Object { $_ -notin $expectedPackages })
$missing = @($expectedPackages | Where-Object { $_ -notin $actualPackages })
Assert-Condition ($unexpected.Count -eq 0) "Unexpected package artifacts: $($unexpected -join ', ')."
Assert-Condition ($missing.Count -eq 0) "Missing package artifacts: $($missing -join ', ')."
Assert-Condition ($actualPackages.Count -eq $expectedPackages.Count) "Expected exactly $($expectedPackages.Count) package artifacts, found $($actualPackages.Count)."

foreach ($name in $expectedPackages) {
    $archive = [IO.Compression.ZipFile]::OpenRead((Join-Path $packageRoot $name))
    try {
        $nuspecEntries = @($archive.Entries | Where-Object { $_.FullName -like '*.nuspec' })
        Assert-Condition ($nuspecEntries.Count -eq 1 -and $nuspecEntries[0].FullName -ceq "$packageId.nuspec") "'$name' must contain exactly the expected nuspec."
        $reader = [IO.StreamReader]::new($nuspecEntries[0].Open())
        try { [xml] $nuspec = $reader.ReadToEnd() }
        finally { $reader.Dispose() }
        $ids = @($nuspec.SelectNodes('/*[local-name()="package"]/*[local-name()="metadata"]/*[local-name()="id"]'))
        $versions = @($nuspec.SelectNodes('/*[local-name()="package"]/*[local-name()="metadata"]/*[local-name()="version"]'))
        Assert-Condition ($ids.Count -eq 1 -and $ids[0].InnerText -ceq $packageId) "'$name' embeds a different package ID."
        Assert-Condition ($versions.Count -eq 1 -and $versions[0].InnerText -ceq $Version) "'$name' embeds a different package version."
    }
    finally { $archive.Dispose() }
}

Write-Output "Release validation passed for KeelMatrix.AiToolContract $Version."
