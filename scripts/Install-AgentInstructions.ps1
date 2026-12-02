[CmdletBinding()]
param(
    [string]$RepositoryRoot,

    [string]$HomePath = $HOME,

    [string]$VSCodePromptsPath
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$StartMarker = "<!-- powershell-validate:start -->"
$EndMarker = "<!-- powershell-validate:end -->"

function Set-ManagedMarkdownSection {
    param(
        [Parameter(Mandatory)]
        [string]$Path,

        [Parameter(Mandatory)]
        [string]$Block,

        [string]$Frontmatter = ""
    )

    $Directory = Split-Path $Path -Parent
    New-Item -ItemType Directory -Path $Directory -Force | Out-Null

    $ManagedSection = "$StartMarker`n$Block`n$EndMarker"
    if (Test-Path -LiteralPath $Path -PathType Leaf) {
        $Existing = (Get-Content -LiteralPath $Path -Raw).TrimEnd()
        $Pattern = "(?s)$([regex]::Escape($StartMarker)).*?$([regex]::Escape($EndMarker))"
        if ($Existing -match $Pattern) {
            $Updated = [regex]::Replace($Existing, $Pattern, $ManagedSection)
        } elseif ($Existing -match 'Always use powershell-validate') {
            Write-Host "Already configured: $Path"
            return
        } else {
            $Updated = "$Existing`n`n$ManagedSection"
        }
    } else {
        $Updated = if ($Frontmatter) { "$Frontmatter`n`n$ManagedSection" } else { $ManagedSection }
    }

    Set-Content -LiteralPath $Path -Value ($Updated + "`n") -Encoding utf8NoBOM -NoNewline
    Write-Host "Updated instructions: $Path"
}

$Frontmatter = @(
    '---'
    'applyTo: "**/*.ps1,**/*.psm1,**/*.psd1"'
    '---'
) -join "`n"

if ($RepositoryRoot) {
    $ResolvedRepo = (Resolve-Path -LiteralPath $RepositoryRoot -ErrorAction Stop).Path
    $GithubRoot = Join-Path $ResolvedRepo ".github"
    $SkillHint = ".github/skills/powershell-validate/SKILL.md or .agents/skills/powershell-validate/SKILL.md (or ~/.agents/skills/powershell-validate/SKILL.md)"
} else {
    $ResolvedHome = (Resolve-Path -LiteralPath $HomePath -ErrorAction Stop).Path
    $SkillHint = "~/.agents/skills/powershell-validate/SKILL.md"
}

$GeneralBlock = @(
    '## PowerShell Validation (powershell-validate)'
    ''
    'When a task involves PowerShell commands, scripts, or modules (`.ps1`, `.psm1`, `.psd1`):'
    "1. Read and follow the ``powershell-validate`` skill at ``$SkillHint`` before generating or editing code."
    '2. Enforce UTF-8 without BOM for PowerShell 7+, ASCII quotes/punctuation, `Set-StrictMode -Version Latest`, and `$ErrorActionPreference = ''Stop''`.'
    '3. Run `scripts/Test-PowerShellValidation.ps1` from the skill against created or modified PowerShell files and fix all errors and warnings before finishing.'
) -join "`n"

$FileBlock = @(
    '# PowerShell instructions'
    ''
    'For every PowerShell task (`.ps1`, `.psm1`, `.psd1`):'
    "1. Load and follow the ``powershell-validate`` agent skill at ``$SkillHint``."
    '2. Guard against PowerShell pitfalls: use `${var}:` before colons in strings, place `$null` on the left of `-eq`/`-ne`, pass `-Depth` to `ConvertTo-Json`, avoid `+=` in loops, use `.PSBase.Keys`/`.PSBase.Values` on hashtables, wrap command output in `@(...)` before `.Count`, and check `$LASTEXITCODE` after native commands piped to `Out-Null`.'
    '3. Validate the result with `scripts/Test-PowerShellValidation.ps1` from the skill before presenting code or committing.'
) -join "`n"

if ($RepositoryRoot) {
    Set-ManagedMarkdownSection -Path (Join-Path $GithubRoot "copilot-instructions.md") -Block $GeneralBlock
    Set-ManagedMarkdownSection -Path (Join-Path (Join-Path $GithubRoot "instructions") "powershell.instructions.md") -Block $FileBlock -Frontmatter $Frontmatter
    foreach ($AgentFile in @("AGENTS.md", "CLAUDE.md")) {
        $AgentPath = Join-Path $ResolvedRepo $AgentFile
        if (Test-Path -LiteralPath $AgentPath -PathType Leaf) {
            Set-ManagedMarkdownSection -Path $AgentPath -Block $GeneralBlock
        }
    }
    return
}

$SharedSkill = Join-Path $ResolvedHome ".agents/skills/powershell-validate"

$CopilotRoot = Join-Path $ResolvedHome ".copilot"
if (Test-Path -LiteralPath $CopilotRoot -PathType Container) {
    Set-ManagedMarkdownSection -Path (Join-Path $CopilotRoot "copilot-instructions.md") -Block $GeneralBlock
    # VS Code's Copilot agent reads personal skills from ~/.copilot/skills only.
    $CopilotSkill = Join-Path (Join-Path $CopilotRoot "skills") "powershell-validate"
    if ((Test-Path -LiteralPath $SharedSkill -PathType Container) -and -not (Test-Path -LiteralPath $CopilotSkill)) {
        New-Item -ItemType Directory -Path $CopilotSkill -Force | Out-Null
        Copy-Item -Path (Join-Path $SharedSkill "*") -Destination $CopilotSkill -Recurse -Force
        Write-Host "Installed Copilot skill copy: $CopilotSkill"
    }
}

$CodeUserRoot = Join-Path $ResolvedHome "AppData/Roaming/Code/User"
if ($VSCodePromptsPath) {
    Set-ManagedMarkdownSection -Path (Join-Path $VSCodePromptsPath "powershell.instructions.md") -Block $FileBlock -Frontmatter $Frontmatter
} elseif (Test-Path -LiteralPath $CodeUserRoot -PathType Container) {
    Set-ManagedMarkdownSection -Path (Join-Path (Join-Path $CodeUserRoot "prompts") "powershell.instructions.md") -Block $FileBlock -Frontmatter $Frontmatter
}

$CodexRoot = Join-Path $ResolvedHome ".codex"
if (Test-Path -LiteralPath $CodexRoot -PathType Container) {
    Set-ManagedMarkdownSection -Path (Join-Path $CodexRoot "AGENTS.md") -Block $GeneralBlock
}

$ClaudeRoot = Join-Path $ResolvedHome ".claude"
if (Test-Path -LiteralPath $ClaudeRoot -PathType Container) {
    $ClaudeBlock = $GeneralBlock.Replace($SkillHint, "~/.claude/skills/powershell-validate/SKILL.md")
    Set-ManagedMarkdownSection -Path (Join-Path $ClaudeRoot "CLAUDE.md") -Block $ClaudeBlock
    $ClaudeSkill = Join-Path (Join-Path $ClaudeRoot "skills") "powershell-validate"
    if ((Test-Path -LiteralPath $SharedSkill -PathType Container) -and -not (Test-Path -LiteralPath $ClaudeSkill)) {
        New-Item -ItemType Directory -Path $ClaudeSkill -Force | Out-Null
        Copy-Item -Path (Join-Path $SharedSkill "*") -Destination $ClaudeSkill -Recurse -Force
        Write-Host "Installed Claude skill copy: $ClaudeSkill"
    }
}

$GeminiRoot = Join-Path $ResolvedHome ".gemini"
if (Test-Path -LiteralPath $GeminiRoot -PathType Container) {
    Set-ManagedMarkdownSection -Path (Join-Path $GeminiRoot "GEMINI.md") -Block $GeneralBlock
}

# Antigravity keeps its global rules and skills in ~/.gemini/config.
$AntigravityRoot = Join-Path (Join-Path $ResolvedHome ".gemini") "config"
if (Test-Path -LiteralPath $AntigravityRoot -PathType Container) {
    $AntigravityBlock = $GeneralBlock.Replace($SkillHint, "~/.gemini/config/skills/powershell-validate/SKILL.md")
    Set-ManagedMarkdownSection -Path (Join-Path $AntigravityRoot "GEMINI.md") -Block $AntigravityBlock
    $AntigravitySkill = Join-Path (Join-Path $AntigravityRoot "skills") "powershell-validate"
    if ((Test-Path -LiteralPath $SharedSkill -PathType Container) -and -not (Test-Path -LiteralPath $AntigravitySkill)) {
        New-Item -ItemType Directory -Path $AntigravitySkill -Force | Out-Null
        Copy-Item -Path (Join-Path $SharedSkill "*") -Destination $AntigravitySkill -Recurse -Force
        Write-Host "Installed Antigravity skill copy: $AntigravitySkill"
    }
}
