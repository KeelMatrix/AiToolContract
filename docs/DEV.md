# Development and validation

The repository pins the SDK in `global.json`, restore sources in `NuGet.config`, and package versions in `Directory.Packages.props`. Package validation requires PowerShell 7 (`pwsh`).

## Focused loop

```powershell
dotnet test .\tests\KeelMatrix.AiToolContract.Tests\KeelMatrix.AiToolContract.Tests.csproj -c Release --filter FullyQualifiedName~RequiredCompositionTests
```

## Full local pass

```powershell
dotnet restore .\KeelMatrix.AiToolContract.sln
dotnet build .\KeelMatrix.AiToolContract.sln -c Release --no-restore
dotnet test .\KeelMatrix.AiToolContract.sln -c Release --no-restore
dotnet format .\KeelMatrix.AiToolContract.sln --verify-no-changes --no-restore
dotnet pack .\src\KeelMatrix.AiToolContract\KeelMatrix.AiToolContract.csproj -c Release --no-restore -o .\artifacts
pwsh -NoProfile -File .\scripts\Test-IdeArtifactIgnores.ps1
pwsh -NoProfile -File .\tests\IdeArtifactIgnores.Tests.ps1
pwsh -NoProfile -File .\tests\VulnerabilityAudit.Tests.ps1
pwsh .\scripts\Invoke-VulnerabilityAudit.ps1 -Solution .\KeelMatrix.AiToolContract.sln -ConfigFile .\NuGet.config
```

The vulnerability audit verifies scan mode, nonempty vulnerability sources, the complete solution project set, and absence of scanner problems, including missing-data warnings. Clean NuGet reports may omit framework details for projects with no findings. Duplicate or case-ambiguous members are rejected before object conversion. The vulnerability audit validates the scanner's JSON structure before walking findings. It requires the scanner's canonical, case-sensitive property names; casing variants are malformed and fail closed. A missing, wrong-type, truncated, or structurally malformed top-level, project, framework, package, or vulnerability node fails closed instead of being treated as a clean audit. Any applicable finding in either top-level or transitive package collections produces a non-zero result.

## Package and archive gate

`keelmatrix.website.json` is the per-package classification declaration. This repository has one public product and one primary package. The manifest also classifies published versions that predate the sentinel tags; no republishing is needed. New packages must contain exactly `keelmatrix-public-product` and `keelmatrix-primary` alongside their existing tags.

```powershell
pwsh -NoProfile -File .\scripts\Test-WebsiteMetadata.ps1
pwsh -NoProfile -File .\tests\WebsiteMetadata.Tests.ps1
```

Both the metadata check and `Verify-Package.ps1` evaluate all projects with the SDK in the supported shipping configuration, `Release`, including imported props/targets and their effective overrides. Packability uses the SDK's case-insensitive `true` comparison. The package gate requires exactly one packable project, the shipping library; tests, smoke consumers, and samples must remain nonpackable. An invalid project set stops the gate before restore.

The metadata check rejects malformed or duplicate manifest members, missing or extra IDs, invalid roles and visibility, primary-count errors, missing/duplicate/conflicting/wrong-case sentinels, classification disagreement, and noncanonical project/repository URLs. `Verify-Package.ps1` runs it before restore and again against the built archive, including preservation of all source tags. CI and release validation use that same package gate and run the metadata negative controls. `WebsiteMetadata.Tests.ps1` also runs real SDK evaluation and packing fixtures for Boolean casing, Release conditions, imported overrides, and accidental sibling packages, with native-process checks of both validation paths. A failure stops validation before publication.

Run the repository-controlled gate from the repository root. It restores the solution, builds the packable project, creates the exact `.nupkg` and `.snupkg`, and inspects their metadata and contents.

```powershell
pwsh -NoProfile -File .\tests\PackageGate.Tests.ps1
pwsh -NoProfile -File .\tests\SymbolMetadata.Tests.ps1 -VerifyBuildOutput
pwsh -NoProfile -File .\scripts\Verify-Package.ps1
```

The default gate fails closed with `MISSING_PACKAGE_ICON` when the repository-root `icon.png` is absent or invalid. The required path is resolved by the `PackageIcon` and pack item entries in `src/KeelMatrix.AiToolContract/KeelMatrix.AiToolContract.csproj`; no project-local icon copy is required.

The optional `-AllowMissingIcon` switch is reserved for local pre-icon diagnostics and is not used by CI or release workflows. When the icon is present, the gate validates its 512x512 dimensions, metadata, package entry, and byte identity.

`Directory.Build.props` enables source-path normalization for Release builds, including direct `dotnet pack`, local package validation, CI, and release workflows. Debug builds retain local source paths for debugging. The package gate reads both target frameworks' portable PDB documents and SourceLink records, requires the normalized `/_/` source root and exact repository commit, and checks the DLLs' CodeView paths. Developer checkout paths fail validation.

## Dependency matrix

Build the minimum supported abstraction package and the current tested package with the repository's central version override:

```powershell
dotnet build .\src\KeelMatrix.AiToolContract\KeelMatrix.AiToolContract.csproj -c Release -p:AiToolContractAbstractionsVersion=10.0.0
dotnet build .\src\KeelMatrix.AiToolContract\KeelMatrix.AiToolContract.csproj -c Release -p:AiToolContractAbstractionsVersion=10.11.1
```

Both endpoints run the semantic regression suite, compile both shipping TFMs, and restore isolated package consumers.

Central transitive pinning promotes `System.Text.Json` to a minimum dependency of 10.0.16 in both packed dependency groups. The package gate checks those groups alongside the `Microsoft.Extensions.AI.Abstractions` range of `[10.0.0, 11.0.0)`. The .NET 8 smoke app checks the loaded JSON product version after exercising the baseline and reports its file version and location.

To run the same tests against the netstandard2.0 library asset on the net8.0 test host, add `-p:AiToolContractTestLibraryFramework=netstandard2.0` to the test-project command. CI does this at both dependency endpoints on each supported operating system.

The shipping assembly is the only project with Public API baselines. The package gate is the canonical local archive inspection command.

## Release validation

The release state is defined by `CHANGELOG.md` and the shipping project's package ID and version. The package gate uses the project's version and release notes and rejects conflicting overrides. After building the package and finalizing its changelog, validate the intended tag without creating it:

```powershell
pwsh -NoProfile -File .\scripts\Validate-Release.ps1 -Version 0.1.1 -Tag v0.1.1 -PackageDirectory .\artifacts\package-gate -RequireFinalizedChangelog
```

The tag workflow runs `Validate-Release.ps1` before authentication or publication. Use exactly one plain `## [X.Y.Z] - YYYY-MM-DD` heading for the target version with a valid date no later than today in UTC. The validator reads the visible Markdown text of headings and notes. A second heading for the same version fails even if it uses emphasis, inline code or a link.

Give each category at least one bullet describing a change. Markup alone and placeholders such as `None`, `N/A`, `No changes` and `Placeholder` do not count. Notes under `Unreleased` or another release cannot fill an empty category.

Draft markers such as `Planned`, `Draft` and `Not yet published` block the release. Explicit holds such as `DO NOT RELEASE`, `Not ready for release` and `Not for publication` also block it, even across line breaks or alongside complete notes.

The initial release uses only `### Added` and describes capabilities without repair history. Later releases can use `### Changed`, `### Fixed` and transition wording to describe differences from a published version. Review the notes against the package for accuracy and relevance.

The validator also rejects unexpected artifacts and mismatches between the tag, project and either archive. Run `pwsh -NoProfile -File ./tests/Validate-Release.Tests.ps1` to exercise the validator and the workflow command with local fixtures.

## Package-reference consumer smoke

After the package gate has produced the archive, create the isolated smoke feed, copy the exact package into it, and run the consumer without a project reference:

```powershell
New-Item -ItemType Directory -Path .\smoke\feed -Force | Out-Null
Copy-Item .\artifacts\package-gate\KeelMatrix.AiToolContract.0.1.1.nupkg .\smoke\feed\KeelMatrix.AiToolContract.0.1.1.nupkg -Force
$smokePackages = Join-Path $env:TEMP 'ai-tool-contract-smoke-packages'
dotnet restore .\smoke\PackageConsumer\PackageConsumer.csproj --configfile .\smoke\PackageConsumer\NuGet.config --packages $smokePackages --no-cache
dotnet build .\smoke\PackageConsumer\PackageConsumer.csproj -c Release --no-restore
dotnet run --project .\smoke\PackageConsumer\PackageConsumer.csproj -c Release --no-restore --no-build
dotnet restore .\smoke\PackageConsumer.NetStandard\PackageConsumer.NetStandard.csproj --configfile .\smoke\PackageConsumer\NuGet.config --packages $smokePackages --no-cache
dotnet build .\smoke\PackageConsumer.NetStandard\PackageConsumer.NetStandard.csproj -c Release --no-restore --packages $smokePackages
```

The consumer captures a real `AIFunction`, round-trips a baseline, verifies clean, adds a required argument, and observes a `Breaking` result. It also checks required output losses and swaps during declaration changes, existing required-member restrictions, malformed Unicode, distinct schema paths, enum membership, both acceptance methods, and component-count limits.

`RecursiveRequiredTests` covers newly required children and unsupported components through capture, baseline round trips, comparison, verification, and both acceptance methods. `SchemaFailureLocationTests` covers counter boundaries, enum-key expansion, and malformed schema decoding in both roles. The package consumer also checks recursive unsupported rejection and failure locations against the built archive.

`RawMemberLocationTests` covers arbitrary names before keyword validation, flat-versus-nested aliases, exact/overflow counters, duplicate and unsupported rejection, and decoder context. It exercises both schema roles at root, property, items, and mixed placements, with valid normalized siblings for comparison and serialization.

The CI/release-equivalent command is `pwsh .\scripts\Invoke-PackageConsumerSmoke.ps1 -PackagePath <exact-nupkg> -Version <package-version> -AbstractionsVersion 10.11.1`; it runs the net8.0 consumer and compiles a separate netstandard2.0 consumer against that exact archive.

Clean up the isolated feed and package cache after the smoke run:

```powershell
Remove-Item -LiteralPath .\smoke\feed -Recurse -Force
Remove-Item -LiteralPath $smokePackages -Recurse -Force -ErrorAction SilentlyContinue
```
