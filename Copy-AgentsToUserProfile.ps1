[CmdletBinding()]
param(
    [ValidateNotNullOrEmpty()]
    [string]$SourceRoot = $PSScriptRoot,

    [string]$TargetRoot = (Join-Path $HOME ".agents"),

    [switch]$RemoveExtraFiles
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

function Get-SourceRelease {
    # Returns the stable release tag and commit of HEAD when the copied files are
    # byte-for-byte the files in that commit; otherwise returns $null. Comparing
    # bytes catches untracked or ignored files and checkout filters such as
    # core.autocrlf, which skills-utils would otherwise reject on update.
    param(
        [Parameter(Mandatory)]
        [string]$Root,

        [Parameter(Mandatory)]
        [string[]]$ContentPaths,

        [Parameter(Mandatory)]
        [string[]]$Files
    )

    if ($null -eq (Get-Command git -CommandType Application -ErrorAction SilentlyContinue)) {
        return $null
    }

    # Same strict, case-sensitive SemVer filter as scripts/Get-NextSkillVersion.ps1.
    $StablePattern = '^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$'
    $Tags = @(git -C $Root tag --points-at HEAD 2>$null)
    if ($LASTEXITCODE -ne 0) {
        return $null
    }

    $StableTags = @($Tags | Where-Object { $_ -cmatch $StablePattern })
    if ($StableTags.Count -eq 0) {
        return $null
    }

    $Tag = $StableTags |
        Sort-Object -Descending -Property @(
            { [bigint]($_.Substring(1) -split '\.')[0] }
            { [bigint]($_.Substring(1) -split '\.')[1] }
            { [bigint]($_.Substring(1) -split '\.')[2] }
        ) |
        Select-Object -First 1
    $Commit = git -C $Root rev-parse HEAD 2>$null
    if ($LASTEXITCODE -ne 0) {
        return $null
    }

    $TreeOutput = (@(git -C $Root ls-tree -r -z HEAD -- @ContentPaths 2>$null) -join "`n")
    if ($LASTEXITCODE -ne 0) {
        return $null
    }

    $CommitBlobs = @{}
    foreach ($Entry in @($TreeOutput.Split([char]0) | Where-Object { $_ })) {
        $Meta, $EntryPath = $Entry -split "`t", 2
        $null, $ObjectType, $ObjectId = $Meta -split ' '
        if ($ObjectType -cne 'blob') {
            return $null
        }
        $CommitBlobs[$EntryPath] = $ObjectId
    }

    if ($CommitBlobs.Count -ne $Files.Count) {
        return $null
    }

    $FileHashes = @(git -C $Root hash-object --no-filters -- @Files 2>$null)
    if ($LASTEXITCODE -ne 0 -or $FileHashes.Count -ne $Files.Count) {
        return $null
    }

    for ($Index = 0; $Index -lt $Files.Count; $Index++) {
        if (-not $CommitBlobs.ContainsKey($Files[$Index]) -or $CommitBlobs[$Files[$Index]] -cne $FileHashes[$Index]) {
            return $null
        }
    }

    [pscustomobject]@{
        Tag    = $Tag
        Commit = "$Commit".Trim()
    }
}

$ResolvedSourceRoot = (Resolve-Path -LiteralPath $SourceRoot -ErrorAction Stop).Path
$SourceSkillFile = Join-Path $ResolvedSourceRoot "SKILL.md"
$SourceFolders = @(
    "scripts"
    "references"
    "assets"
    "agents"
)

if (-not (Test-Path -LiteralPath $SourceSkillFile -PathType Leaf)) {
    throw "Skill entrypoint not found: $SourceSkillFile"
}

$SkillContent = Get-Content -LiteralPath $SourceSkillFile -Raw
$SkillNameMatch = [regex]::Match(
    $SkillContent,
    '(?m)^name:\s*(?<Name>[A-Za-z0-9][A-Za-z0-9._-]*)\s*$'
)

if (-not $SkillNameMatch.Success) {
    throw "A valid skill name was not found in: $SourceSkillFile"
}

$SkillName = $SkillNameMatch.Groups["Name"].Value
$TargetSkillRoot = Join-Path (Join-Path $TargetRoot "skills") $SkillName
$SourceFiles = @(
    Get-Item -LiteralPath $SourceSkillFile

    foreach ($Folder in $SourceFolders) {
        $Source = Join-Path $ResolvedSourceRoot $Folder

        if (Test-Path -LiteralPath $Source -PathType Container) {
            Get-ChildItem -LiteralPath $Source -Recurse -File
        }
    }
)
$SourceRelativePaths = @{}
$ManagedFiles = [ordered]@{}

Write-Host "Copying ${SkillName} to:"
Write-Host "  $TargetSkillRoot"

foreach ($SourceFile in $SourceFiles) {
    $RelativePath = [System.IO.Path]::GetRelativePath(
        $ResolvedSourceRoot,
        $SourceFile.FullName
    )
    $SourceRelativePaths[$RelativePath] = $true
    $TargetFile = Join-Path $TargetSkillRoot $RelativePath
    $TargetDirectory = Split-Path $TargetFile -Parent

    New-Item -ItemType Directory -Path $TargetDirectory -Force | Out-Null
    Copy-Item -LiteralPath $SourceFile.FullName -Destination $TargetFile -Force
    $NormalizedRelativePath = $RelativePath.Replace('\', '/')
    $ManagedFiles[$NormalizedRelativePath] = (Get-FileHash -LiteralPath $TargetFile -Algorithm SHA256).Hash
}

# Record the real release for a clean checkout of a stable tag. Otherwise record
# the v1.0.0 baseline, so skills-utils offers an update to the latest release.
$ReleaseTag = "v1.0.0"
$ReleaseCommit = "6f580ef2d4b805c3931ea8d649c127103b8f55c5"
$Release = Get-SourceRelease -Root $ResolvedSourceRoot -ContentPaths (@("SKILL.md") + $SourceFolders) -Files @($ManagedFiles.PSBase.Keys)
if ($null -ne $Release) {
    $ReleaseTag = $Release.Tag
    $ReleaseCommit = $Release.Commit
    Write-Host "Recording release ${ReleaseTag} ($ReleaseCommit)"
} else {
    Write-Host "Source files do not match a stable release tag; recording baseline ${ReleaseTag}"
}
$ReceiptName = ".skills-utils-install.json"
$SourceRelativePaths[$ReceiptName] = $true
$ReceiptPath = Join-Path $TargetSkillRoot $ReceiptName
$Receipt = [ordered]@{
    Version    = 2
    Repository = "dknn/skills-PSValidate"
    Commit     = $ReleaseCommit
    Selection  = "Stable"
    Tag        = $ReleaseTag
    SeenTags   = @{ $ReleaseTag = $ReleaseCommit }
    Files      = $ManagedFiles
}
$Receipt | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $ReceiptPath -Encoding utf8NoBOM

if ($RemoveExtraFiles) {
    Get-ChildItem -LiteralPath $TargetSkillRoot -Recurse -File -Force | ForEach-Object {
        $RelativePath = [System.IO.Path]::GetRelativePath(
            $TargetSkillRoot,
            $_.FullName
        )

        if (-not $SourceRelativePaths.ContainsKey($RelativePath)) {
            Remove-Item -LiteralPath $_.FullName -Force
        }
    }
}

Write-Host "Installed ${SkillName}: $TargetSkillRoot"
