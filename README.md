# PowerShell Validate

An agent skill that makes AI coding agents check the PowerShell they write.
It works with **Claude Code**, **OpenAI Codex**, and **GitHub Copilot**.

AI agents often produce PowerShell that looks right but does not work: smart
quotes from copy-paste, a UTF-16 or BOM file written by another shell,
`"$name: ..."` inside a string, `$x -eq $null` on an array, or a silent
`ConvertTo-Json` that cuts off nested data. This skill gives the agent a
validator script and a short workflow: run the validator, fix what it reports,
run it again, and only then hand the code back.

You can also run the validator yourself, in a pre-commit hook, or in CI.

## Contents

- [What the validator checks](#what-the-validator-checks)
- [Requirements](#requirements)
- [Install](#install)
- [Use with Claude Code](#use-with-claude-code)
- [Use with Codex](#use-with-codex)
- [Use with GitHub Copilot](#use-with-github-copilot)
- [Install in a team repository](#install-in-a-team-repository)
- [Run the validator directly](#run-the-validator-directly)
- [Update](#update)
- [Development](#development)
- [Versions and releases](#versions-and-releases)
- [Official documentation](#official-documentation)
- [License](#license)

## What the validator checks

`scripts/Test-PowerShellValidation.ps1` makes two passes over each file.

**Encoding and characters** (raw bytes and text):

- Smart quotes, guillemets, en and em dashes, ellipsis, and non-breaking spaces.
- UTF-8 BOM presence, with an optional expected-BOM check.
- Null bytes from UTF-16 saves, and mixed line endings.
- Danish mojibake such as `Ã¦` and `Ã¸`, plus optional warnings for plain `æøå`.

**Code** (the real PowerShell parser and its AST, so comments and strings never
cause false hits):

| Rule | What it catches |
| --- | --- |
| `parse-error` | Real syntax errors, with line numbers |
| `herestring-header` | Text after `@"` or `@'` on the same line |
| `variable-colon` | `"$name: ..."` in a double-quoted string; use `"${name}: ..."` |
| `null-comparison` | `$x -eq $null`; put `$null` on the left |
| `assignment-in-condition` | `if ($x = ...)` where `-eq` was likely meant |
| `convertto-json-depth` | `ConvertTo-Json` without `-Depth` |
| `lastexitcode-check` | `tool.exe ... \| Out-Null` with no `$LASTEXITCODE` check |
| `array-plus-equals` | `+=` array growth in a loop body (quadratic) |

**Heuristic line checks**: `Rename-Item -NewName` given a full path
(`rename-item-newname-path`), `.Keys`/`.Values` on a hashtable
(`dictionary-member-shadowing`), and `.Count` on command output that is not
wrapped in `@(...)` (`unwrapped-command-count`).

Example output:

```text
[ERROR] C:\temp\demo.ps1:2 variable-colon - Double-quoted string contains $var: - use ${var}: to delimit the variable name.
[WARNING] C:\temp\demo.ps1:2 null-comparison - Comparison has $null on the right. Use "$null -eq $x" so a collection on the left cannot change the result.
[WARNING] C:\temp\demo.ps1:3 convertto-json-depth - ConvertTo-Json is used without -Depth (default depth truncates nested objects).
```

The full catalog, with examples and triage hints, is in
[references/checks.md](references/checks.md). The instructions the agent
follows are in [SKILL.md](SKILL.md).

## Requirements

- PowerShell 7 or later (`pwsh`) on Windows, macOS, or Linux.
- Git, to clone this repository.
- At least one of Claude Code, Codex, or GitHub Copilot.

## Install

Clone the repository and run two scripts from its root:

```powershell
git clone https://github.com/dknn/skills-PSValidate.git
cd skills-PSValidate

# 1. Copy the skill to ~/.agents/skills/powershell-validate
pwsh -NoProfile -File ./Copy-AgentsToUserProfile.ps1

# 2. Tell every installed agent to always use the skill for PowerShell work
pwsh -NoProfile -File "$HOME/.agents/skills/powershell-validate/scripts/Install-AgentInstructions.ps1"
```

**Step 1** copies `SKILL.md`, `scripts/`, `references/`, and `agents/` to
`~/.agents/skills/powershell-validate`. Existing files with the same name are
overwritten; other files are kept unless you pass `-RemoveExtraFiles`. It also
writes `.skills-utils-install.json` with file hashes, so the install can be
updated later (see [Update](#update)).

The receipt records the real version (for example `v1.3.0`) only when the
copied files match a stable release tag byte for byte. In every other case it
records the baseline `v1.0.0`, so the updater offers the latest stable
release. That includes a branch, an untagged commit, local changes, extra
untracked files, and line endings converted by `core.autocrlf` (the Git for
Windows default). To record the real version, clone the release tag without
line-ending conversion:

```powershell
git clone -c core.autocrlf=false --branch v1.3.0 https://github.com/dknn/skills-PSValidate.git
```

**Step 2** detects which agents are installed and adds a short rule to each
one's global instruction file. The rule tells the agent to load the skill for
every PowerShell task and to run the validator before finishing:

| Agent | Detected by | File it updates |
| --- | --- | --- |
| Claude Code | `~/.claude` | `~/.claude/CLAUDE.md`, and copies the skill to `~/.claude/skills/powershell-validate` if it is missing |
| Codex | `~/.codex` | `~/.codex/AGENTS.md` |
| GitHub Copilot | `~/.copilot` | `~/.copilot/copilot-instructions.md`, and copies the skill to `~/.copilot/skills/powershell-validate` if it is missing |
| VS Code Copilot (Windows) | `AppData/Roaming/Code/User` | `prompts/powershell.instructions.md` (applies to `*.ps1`, `*.psm1`, `*.psd1`) |
| Gemini CLI | `~/.gemini` | `~/.gemini/GEMINI.md` |
| Google Antigravity | `~/.gemini/config` | `~/.gemini/config/GEMINI.md`, and copies the skill to `~/.gemini/config/skills/powershell-validate` if it is missing |

The script only writes inside its own
`<!-- powershell-validate:start -->` ... `<!-- powershell-validate:end -->`
block. Your other instructions are left alone, and running it again only
refreshes that block. Use `-VSCodePromptsPath` to point it at a different
VS Code prompts folder.

Step 2 is optional. Without it, each agent still finds the skill and uses it
when a request matches the skill description. With it, the agent uses the
skill for every PowerShell task, including small one-off commands.

## Use with Claude Code

Claude Code reads personal skills from `~/.claude/skills`, not from
`~/.agents/skills`. Step 2 of the install copies the skill there for you. To
place it there yourself, pick one of these:

```powershell
# A second copy
pwsh -NoProfile -File ./Copy-AgentsToUserProfile.ps1 -TargetRoot (Join-Path $HOME ".claude")
```

```powershell
# Or a Windows junction to the shared copy
$SharedSkill = Join-Path $HOME ".agents\skills\powershell-validate"
$ClaudeSkills = Join-Path $HOME ".claude\skills"
New-Item -ItemType Directory -Path $ClaudeSkills -Force | Out-Null
New-Item -ItemType Junction -Path (Join-Path $ClaudeSkills "powershell-validate") -Target $SharedSkill | Out-Null
```

```bash
# Or a symbolic link on macOS or Linux
mkdir -p ~/.claude/skills
ln -s ~/.agents/skills/powershell-validate ~/.claude/skills/powershell-validate
```

**Use it:**

- Ask for PowerShell work as usual, for example "write a script that cleans
  up old log files". Claude loads the skill on its own when the request
  matches, and always when the `CLAUDE.md` rule from step 2 is present.
- Call it directly with `/powershell-validate`, optionally followed by a
  file or folder: `/powershell-validate ./scripts`.
- Restart Claude Code if `~/.claude/skills` did not exist when the session
  started.

## Use with Codex

Codex reads personal skills from `~/.agents/skills`, so step 1 is all it needs.
The file `agents/openai.yaml` gives Codex the display name and a default prompt.

**Use it:**

- Ask for PowerShell work as usual. Codex selects the skill when the request
  matches, and always when the `~/.codex/AGENTS.md` rule from step 2 is
  present.
- Mention it in a prompt: `Use $powershell-validate to check deploy.ps1`.
- Open `/skills` to confirm that Codex found it. Restart Codex if a newly
  installed skill does not show up.

## Use with GitHub Copilot

**Copilot CLI** reads personal skills from `~/.agents/skills` or
`~/.copilot/skills`, so step 1 is enough.

- Run `/skills reload`, then `/skills get powershell-validate` (or
  `/skills list`) to confirm that Copilot found it.
- Name it in a prompt with a slash, for example
  `Use the /powershell-validate skill to check deploy.ps1`, or just ask for
  PowerShell work and Copilot selects it when the request matches.

**Copilot in VS Code** (the Copilot agent harness) reads personal skills from
`~/.copilot/skills`, not from `~/.agents/skills`. Step 2 copies the skill
there when `~/.copilot` exists. If it did not exist when you ran step 2, add
the copy yourself:

```powershell
pwsh -NoProfile -File ./Copy-AgentsToUserProfile.ps1 -TargetRoot (Join-Path $HOME ".copilot")
```

Then type `/` in the chat input to see the skill. On Windows, step 2 also
writes `prompts/powershell.instructions.md` in the VS Code user folder
(`%APPDATA%\Code\User`). VS Code only applies user-profile instructions in its
older Local harness, which VS Code has deprecated, so do not rely on that file
alone.

**Copilot coding agent on GitHub.com** only sees what is in the repository.
Use the [team repository install](#install-in-a-team-repository) below.

## Install in a team repository

To share the skill with everyone who works in a repository, commit it to the
repository and add repository-level instructions.

```powershell
$ProjectRoot = "C:\path\to\target-repository"

# 1. Copy the skill to <repository>/.agents/skills/powershell-validate
pwsh -NoProfile -File ./Copy-AgentsToUserProfile.ps1 -TargetRoot (Join-Path $ProjectRoot ".agents")

# 2. Add repository instructions
pwsh -NoProfile -File ./scripts/Install-AgentInstructions.ps1 -RepositoryRoot $ProjectRoot
```

With `-RepositoryRoot`, step 2 writes `.github/copilot-instructions.md` and
`.github/instructions/powershell.instructions.md`, and adds the rule to
`AGENTS.md` and `CLAUDE.md` if those files already exist. It does not touch
your personal instruction files.

Where each agent looks for project skills:

| Agent | Project skill folder |
| --- | --- |
| Codex | `.agents/skills` |
| GitHub Copilot (CLI and coding agent) | `.agents/skills`, `.github/skills`, or `.claude/skills` |
| Copilot in VS Code | `.github/skills` |
| Claude Code | `.claude/skills` only |

The instruction files from step 2 name the skill's path, so an agent that
follows them finds the skill even when its folder is not one the agent scans.

For Claude Code, keep the skill in `.agents/skills` and add a junction (or a
second copy) under `.claude/skills`. Run this from the repository root, and
only if `.claude/skills/powershell-validate` does not exist yet:

```powershell
$SharedSkill = (Resolve-Path ".agents\skills\powershell-validate").Path
New-Item -ItemType Directory -Path ".claude\skills" -Force | Out-Null
New-Item -ItemType Junction -Path ".claude\skills\powershell-validate" -Target $SharedSkill | Out-Null
```

A junction does not survive a Git clone on other machines. If teammates use
Claude Code, commit a second full copy under `.claude/skills/powershell-validate`
instead.

## Run the validator directly

```powershell
# One file
pwsh -NoProfile -File scripts/Test-PowerShellValidation.ps1 -Path ./deploy.ps1

# A folder, recursively, and fail on warnings too
pwsh -NoProfile -File scripts/Test-PowerShellValidation.ps1 -Path ./src -Recurse -FailOn Warning
```

| Parameter | Values | Default | Purpose |
| --- | --- | --- | --- |
| `-Path` | file or folder | required | What to validate |
| `-Recurse` | switch | off | Include subfolders |
| `-ExpectedBom` | `Any`, `Present`, `Absent` | `Any` | Require or forbid a UTF-8 BOM. Use `Absent` for PowerShell 7+ |
| `-WarnOnDanishLetters` | switch | off | Warn on plain `æøå` |
| `-FailOn` | `Error`, `Warning`, `None` | `Error` | Which severity gives exit code 1 |

The exit code is `0` when nothing at or above the `-FailOn` level was found,
and `1` otherwise, so the script works as a CI or pre-commit gate.

## Update

`Copy-AgentsToUserProfile.ps1` writes an install receipt, so you can install
and update with `$update-dknn-skills` from
[skills-utils](https://github.com/dknn/skills-utils). It follows stable
releases by default.

To update by hand, pull this repository and run step 1 again. Step 2 does not
replace the copies in `~/.claude/skills`, `~/.copilot/skills`, and
`~/.gemini/config/skills` once they exist, so update them too with
`-TargetRoot` set to `~/.claude`, `~/.copilot`, or `~/.gemini/config`, or use
junctions.

## Development

Run the validator on the repository itself:

```powershell
pwsh -NoProfile -File scripts/Test-PowerShellValidation.ps1 -Path . -Recurse
```

Run the behavior tests with command coverage (needs Pester 6.2.0):

```powershell
pwsh -NoProfile -File ./tests/Invoke-Coverage.ps1
```

The run fails when command coverage is 98 percent or lower and writes the
report to `coverage/coverage.xml`. GitHub Actions runs the same check on
Windows and Linux for every pull request.

## Versions and releases

Releases use stable SemVer tags (`vMAJOR.MINOR.PATCH`). The next version is
calculated from conventional commits since the last tag: `fix`, `test`, and
`docs` bump patch, `feat` bumps minor, and `!` or a `BREAKING CHANGE:` footer
bumps major.

To release, merge a pull request after `Validate (windows-latest)` and
`Validate (ubuntu-latest)` pass, then run **Actions > Release > Run workflow**
on `main`. The workflow validates the commit again, creates the tag, and
publishes an immutable release. Tags are never moved or reused; publish a new
version to correct a release.

`main` requires pull requests, passing checks, an up-to-date branch, and
resolved conversations. Force pushes and deletion are blocked.

## Official documentation

- [Claude Code: skills](https://code.claude.com/docs/en/skills)
- [Codex: build skills](https://learn.chatgpt.com/docs/build-skills)
- [GitHub Copilot: about agent skills](https://docs.github.com/en/copilot/concepts/agents/about-agent-skills)
- [Copilot CLI: add skills](https://docs.github.com/en/copilot/how-tos/copilot-cli/customize-copilot/add-skills)
- [VS Code: agent skills](https://code.visualstudio.com/docs/copilot/customization/agent-skills)
- [Gemini CLI: agent skills](https://geminicli.com/docs/cli/skills/)
- [Google Antigravity: agent skills](https://antigravity.google/docs/skills)

## License

[MIT](LICENSE)
