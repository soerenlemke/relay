# Installs or updates relay in a git repository.
#
# Usage:
#   .\install.ps1 -Path C:\dev\my-repo                 detect language
#   .\install.ps1 -Path C:\dev\my-repo -Preset dotnet
#
# Running it again updates the managed files (agents, scripts, docs) and keeps
# relay.config.json, your AGENTS.md content outside the relay block and your
# own entries in .claude/settings.json.
# Works with Windows PowerShell 5.1 and PowerShell 7.
param(
    [string]$Path = (Get-Location).Path,
    [ValidateSet('auto', 'rust', 'dotnet', 'node', 'python', 'generic')]
    [string]$Preset = 'auto'
)
$ErrorActionPreference = 'Stop'

$source = $PSScriptRoot
$target = (Resolve-Path $Path).Path
if (-not (Test-Path (Join-Path $target '.git'))) { throw "$target is not the root of a git repository." }

# Writes UTF-8 without BOM: a BOM in front of '---' breaks agent frontmatter.
$utf8 = New-Object System.Text.UTF8Encoding $false
function Write-File([string]$relative, [string]$content) {
    $full = Join-Path $target $relative
    $dir = Split-Path $full -Parent
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $content = $content -replace "`r`n", "`n"
    [System.IO.File]::WriteAllText($full, $content, $utf8)
    Write-Host "  wrote $relative"
}
function Read-Source([string]$relative) {
    return [System.IO.File]::ReadAllText((Join-Path $source $relative), $utf8)
}

Write-Host "Installing relay into $target"

# --- relay.config.json (never overwritten) ---------------------------------

$configPath = Join-Path $target 'relay.config.json'
if (Test-Path $configPath) {
    Write-Host "  keeping existing relay.config.json"
} else {
    if ($Preset -eq 'auto') {
        $Preset = 'generic'
        if (Test-Path (Join-Path $target 'Cargo.toml')) { $Preset = 'rust' }
        elseif (Get-ChildItem $target -Filter '*.sln*' -ErrorAction SilentlyContinue) { $Preset = 'dotnet' }
        elseif (Get-ChildItem $target -Filter '*.csproj' -Recurse -Depth 3 -ErrorAction SilentlyContinue | Select-Object -First 1) { $Preset = 'dotnet' }
        elseif (Test-Path (Join-Path $target 'package.json')) { $Preset = 'node' }
        elseif (Test-Path (Join-Path $target 'pyproject.toml')) { $Preset = 'python' }
    }
    Write-Host "  preset: $Preset"
    Write-File 'relay.config.json' (Read-Source "presets/$Preset.json")
}
$config = [System.IO.File]::ReadAllText($configPath, $utf8) | ConvertFrom-Json
$mainBranch = 'main'
if ($config.mainBranch) { $mainBranch = $config.mainBranch }
# Skills are optional: older configs without a "skills" section count as off.
$skillsOn = [bool]($config.skills -and $config.skills.enabled)
# "vendored": relay copies its pinned skills into the repo (default).
# "plugin":   skills come from each tool's plugin marketplace.
$skillsSource = 'vendored'
if ($skillsOn -and $config.skills.source) { $skillsSource = [string]$config.skills.source }
$vendorDir = Join-Path $source 'vendor/mattpocock-skills'
$vendor = $null
if (Test-Path (Join-Path $vendorDir 'SOURCE.json')) {
    $vendor = [System.IO.File]::ReadAllText((Join-Path $vendorDir 'SOURCE.json'), $utf8) | ConvertFrom-Json
}

# --- AGENTS.md (only the relay block is managed) ---------------------------

$block = Read-Source 'template/AGENTS.md'
$block = $block.Replace('{{mainBranch}}', $mainBranch)
$block = $block.Replace('{{format}}', $config.commands.format)
$block = $block.Replace('{{formatCheck}}', $config.commands.formatCheck)
$block = $block.Replace('{{lint}}', $config.commands.lint)
$block = $block.Replace('{{test}}', $config.commands.test)
$skillsBlock = ''
if ($skillsOn) { $skillsBlock = (Read-Source 'template/agents-skills-block.md').TrimEnd() + "`n" }
$block = $block.Replace('{{skillsBlock}}', $skillsBlock)
$block = $block.Trim()

$agentsPath = Join-Path $target 'AGENTS.md'
if (Test-Path $agentsPath) {
    $existing = [System.IO.File]::ReadAllText($agentsPath, $utf8) -replace "`r`n", "`n"
    $begin = $existing.IndexOf('<!-- relay:begin -->')
    $endMarker = '<!-- relay:end -->'
    $end = $existing.IndexOf($endMarker)
    if ($begin -ge 0 -and $end -gt $begin) {
        $updated = $existing.Substring(0, $begin) + $block + $existing.Substring($end + $endMarker.Length)
    } else {
        $updated = $existing.TrimEnd() + "`n`n" + $block + "`n"
    }
    Write-File 'AGENTS.md' $updated
} else {
    Write-File 'AGENTS.md' ("# AGENTS.md`n`nInstructions for coding agents in this repository.`n`n" + $block + "`n")
}

# --- Agent definitions for Copilot and Claude Code (managed) ---------------

$roles = [ordered]@{
    research = @{
        description = 'Researches a question using the codebase and the web, then writes a findings note and an implementation spec. Never edits source code.'
        claude      = "tools: Read, Glob, Grep, WebSearch, WebFetch, Write, Edit"
    }
    build    = @{
        description = 'Implements exactly one task from an approved spec in docs/specs/, runs the checks, then stops for human review.'
        claude      = ''
    }
    review   = @{
        description = "Reviews the build agent's changes for one spec task, explains them to the human and drafts feedback. Never edits files."
        claude      = "tools: Read, Glob, Grep, Bash`ndisallowedTools: Write, Edit"
    }
}

foreach ($role in $roles.Keys) {
    $info = $roles[$role]
    $body = (Read-Source "template/agents/$role.md").Trim()
    $skillsFile = "template/agents/$role.skills.md"
    if ($skillsOn -and (Test-Path (Join-Path $source $skillsFile))) {
        $body += "`n`n" + (Read-Source $skillsFile).Trim()
    }

    $copilot = "---`nname: $role`ndescription: $($info.description)`n---`n`n$body`n"
    Write-File ".github/agents/$role.agent.md" $copilot

    $claudeHead = "---`nname: $role`ndescription: $($info.description)`n"
    if ($info.claude) { $claudeHead += "$($info.claude)`n" }
    $roleCfg = $config.roles.$role
    if ($roleCfg -and $roleCfg.provider -eq 'claude' -and $roleCfg.model -and $roleCfg.model -ne 'auto') {
        $claudeHead += "model: $($roleCfg.model)`n"
    }
    Write-File ".claude/agents/$role.md" ($claudeHead + "---`n`n$body`n")
}

# --- .claude/settings.json (merge, keep user entries) ----------------------

$allow = @('Read', 'Glob', 'Grep', 'WebSearch', 'WebFetch', 'Edit(docs/**)',
           'Bash(git diff:*)', 'Bash(git status:*)', 'Bash(git log:*)')
$allow += @($config.shellAllow | ForEach-Object { "Bash($($_):*)" })
$deny = @('Read(.env)', 'Read(.env.*)', 'Bash(git commit:*)', 'Bash(git push:*)', 'Bash(git merge:*)')

$settingsPath = Join-Path $target '.claude/settings.json'
$settings = $null
if (Test-Path $settingsPath) { $settings = [System.IO.File]::ReadAllText($settingsPath, $utf8) | ConvertFrom-Json }
$oldAllow = @(); $oldDeny = @()
if ($settings -and $settings.permissions) {
    if ($settings.permissions.allow) { $oldAllow = @($settings.permissions.allow) }
    if ($settings.permissions.deny)  { $oldDeny  = @($settings.permissions.deny) }
}
$mergedAllow = @($oldAllow + $allow | Select-Object -Unique)
$mergedDeny  = @($oldDeny + $deny | Select-Object -Unique)
if (-not $settings) { $settings = New-Object PSObject }
# Ordered, so repeated installs do not reorder the file.
$permissions = [pscustomobject][ordered]@{ allow = $mergedAllow; deny = $mergedDeny }
$settings | Add-Member -NotePropertyName permissions -NotePropertyValue $permissions -Force
Write-File '.claude/settings.json' (($settings | ConvertTo-Json -Depth 10) + "`n")

# --- Spec template, docs and scripts (managed) -----------------------------

Write-File 'docs/specs/_TEMPLATE.md' (Read-Source 'template/docs/specs/_TEMPLATE.md')
if (-not (Test-Path (Join-Path $target 'docs/research'))) { Write-File 'docs/research/.gitkeep' '' }
Write-File 'docs/RELAY.md' (Read-Source 'docs/WORKFLOW.md')
if ($skillsOn) {
    # Per-repo configuration the skills expect, so /setup-matt-pocock-skills
    # is not needed and the skills follow relay's spec files.
    Write-File 'docs/agents/issue-tracker.md' (Read-Source 'template/docs/agents/issue-tracker.md')
    Write-File 'docs/agents/domain.md' (Read-Source 'template/docs/agents/domain.md')
}
Write-File 'scripts/relay.ps1' (Read-Source 'scripts/relay.ps1')

# --- Vendored skills in .claude/skills (managed) ------------------------------
# Copilot CLI and Claude Code both read project skills from .claude/skills.

$skillsTarget = Join-Path $target '.claude/skills'
if ($vendor) {
    if ($skillsOn -and $skillsSource -eq 'vendored') {
        foreach ($name in @($vendor.skills)) {
            $from = Join-Path $vendorDir "skills/$name"
            if (-not (Test-Path $from)) { continue }
            $dest = Join-Path $skillsTarget $name
            if (Test-Path $dest) { Remove-Item -Recurse -Force $dest }
            if (-not (Test-Path $skillsTarget)) { New-Item -ItemType Directory -Path $skillsTarget -Force | Out-Null }
            Copy-Item -Recurse $from $dest
        }
        Copy-Item (Join-Path $vendorDir 'LICENSE') (Join-Path $skillsTarget 'LICENSE-mattpocock-skills') -Force
        $note = "# Skills`n`nThe skills in this folder are copied from $($vendor.source) " +
                "(commit $($vendor.commit), $($vendor.date)) by relay and are MIT licensed, " +
                "see LICENSE-mattpocock-skills. Managed by relay: install.ps1 overwrites them. " +
                "Update relay's vendored copy with update-skills.ps1, then run install.ps1 again.`n"
        Write-File '.claude/skills/README-relay.md' $note
        Write-Host "  copied $(@($vendor.skills).Count) skills to .claude/skills (commit $($vendor.commit.Substring(0, 7)))"
    } else {
        # Remove copies relay made earlier, so no skill is loaded twice.
        foreach ($name in @($vendor.skills)) {
            $dest = Join-Path $skillsTarget $name
            if (Test-Path (Join-Path $dest 'SKILL.md')) { Remove-Item -Recurse -Force $dest; Write-Host "  removed .claude/skills/$name" }
        }
        foreach ($f in @('LICENSE-mattpocock-skills', 'README-relay.md')) {
            if (Test-Path (Join-Path $skillsTarget $f)) { Remove-Item -Force (Join-Path $skillsTarget $f) }
        }
    }
}

if ($skillsOn -and $skillsSource -eq 'plugin') {
    Write-Host ""
    Write-Host "Skills come from plugins. Install them once per machine:"
    Write-Host "  Copilot: copilot plugin marketplace add mattpocock/skills"
    Write-Host "           copilot plugin install mattpocock-skills@mattpocock"
    Write-Host "  Claude:  claude plugin install mattpocock-skills@claude-plugins-official"
}

Write-Host ""
Write-Host "Done. Next steps:"
Write-Host "  1. Check relay.config.json (commands, models, github.host)."
Write-Host "  2. Re-run install.ps1 if you changed commands or Claude models."
Write-Host "  3. Commit: git add -A; git commit -m 'chore: install relay'"
Write-Host "  4. Check:  .\scripts\relay.ps1 doctor"
Write-Host "  5. Start:  .\scripts\relay.ps1 research `"What do you want to build?`""
