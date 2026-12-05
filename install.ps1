# Installs or updates relay in a git repository.
#
# Usage:
#   .\install.ps1 -Path C:\dev\my-repo                 detect language
#   .\install.ps1 -Path C:\dev\my-repo -Preset dotnet
#
# Running it again updates the managed files (agents, scripts, docs) and keeps
# relay.config.json, your AGENTS.md content outside the relay block and your
# own entries in .claude/settings.json.
#
# Skills in .claude/skills are only replaced or removed when relay installed
# them and nobody changed them since. Skills you added or edited yourself are
# left alone (with a warning); -ForceSkills replaces them anyway.
# Works with Windows PowerShell 5.1 and PowerShell 7.
param(
    [string]$Path = (Get-Location).Path,
    [ValidateSet('auto', 'rust', 'dotnet', 'node', 'python', 'generic')]
    [string]$Preset = 'auto',
    [switch]$ForceSkills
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
    $claudeTools = $info.claude
    # An explicit tool list hides the Skill tool unless it is named.
    if ($skillsOn -and $claudeTools -match '^tools: ') { $claudeTools = $claudeTools -replace '^(tools: [^\r\n]*)', '$1, Skill' }
    # code-review runs its checks in sub-agents; the review agent may only
    # start the read-only review-helper, so nothing it starts can edit files.
    if ($skillsOn -and $role -eq 'review') { $claudeTools = $claudeTools -replace '^(tools: [^\r\n]*)', '$1, Agent(review-helper)' }
    if ($claudeTools) { $claudeHead += "$claudeTools`n" }
    $roleCfg = $config.roles.$role
    if ($roleCfg -and $roleCfg.provider -eq 'claude' -and $roleCfg.model -and $roleCfg.model -ne 'auto') {
        $claudeHead += "model: $($roleCfg.model)`n"
    }
    Write-File ".claude/agents/$role.md" ($claudeHead + "---`n`n$body`n")
}

# Read-only sub-agent for skills that split a review into parallel checks.
$helperPath = '.claude/agents/review-helper.md'
if ($skillsOn) {
    $helperHead = "---`nname: review-helper`ndescription: Read-only helper of the review agent. Checks a diff along one axis (for example coding standards or the spec) and reports findings. Never edits files.`ntools: Read, Glob, Grep, Bash`ndisallowedTools: Write, Edit`n"
    $reviewCfg = $config.roles.review
    if ($reviewCfg -and $reviewCfg.provider -eq 'claude' -and $reviewCfg.model -and $reviewCfg.model -ne 'auto') { $helperHead += "model: $($reviewCfg.model)`n" }
    Write-File $helperPath ($helperHead + "---`n`n" + (Read-Source 'template/agents/review-helper.md').Trim() + "`n")
} elseif (Test-Path (Join-Path $target $helperPath)) {
    Remove-Item -Force (Join-Path $target $helperPath)
    Write-Host "  removed $helperPath (skills off)"
}

# --- .claude/settings.json (merge, keep user entries) ----------------------

$allow = @('Read', 'Glob', 'Grep', 'WebSearch', 'WebFetch', 'Edit(docs/**)',
           'Bash(git diff:*)', 'Bash(git status:*)', 'Bash(git log:*)')
$allow += @($config.shellAllow | ForEach-Object { "Bash($($_):*)" })
if ($skillsOn) { $allow += 'Skill' }
$deny = @('Read(.env)', 'Read(.env.*)', 'Bash(git commit:*)', 'Bash(git push:*)', 'Bash(git merge:*)',
          'Bash(git rebase:*)', 'Bash(git reset:*)')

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
# "attribution": false in the config: Claude Code adds no co-author lines or
# "Generated with" footers to commits and pull requests.
if ($config.PSObject.Properties.Name -contains 'attribution') {
    if ($config.attribution -eq $false) {
        $settings | Add-Member -NotePropertyName attribution -NotePropertyValue ([pscustomobject][ordered]@{ commit = ''; pr = '' }) -Force
    } elseif ($settings.PSObject.Properties.Name -contains 'attribution') {
        $settings.PSObject.Properties.Remove('attribution')
    }
}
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
# Record which relay commit this is, so doctor (and bug reports) can show it.
$version = 'unknown'
if (Test-Path (Join-Path $source '.git')) {
    $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    $sha = (git -C $source rev-parse --short HEAD 2>$null)
    $dirty = (git -C $source status --porcelain 2>$null)
    $ErrorActionPreference = $old
    if ($sha) { $version = "$sha".Trim(); if ($dirty) { $version += '+local' } }
}
Write-File 'scripts/relay.ps1' ((Read-Source 'scripts/relay.ps1').Replace("`$relayVersion = 'dev'", "`$relayVersion = '$version'"))
Write-File 'scripts/relay-hook.ps1' (Read-Source 'scripts/relay-hook.ps1')

# Logs and the per-session hook settings stay out of git.
$gitignorePath = Join-Path $target '.gitignore'
$gitignore = ''
if (Test-Path $gitignorePath) { $gitignore = [System.IO.File]::ReadAllText($gitignorePath, $utf8) -replace "`r`n", "`n" }
$missing = @('/.relay/', '/.claude/settings.local.json') | Where-Object { -not ($gitignore -split "`n" -contains $_) }
if ($missing) {
    $add = "`n# relay: logs and local agent settings`n" + (($missing) -join "`n") + "`n"
    Write-File '.gitignore' ($gitignore.TrimEnd() + "`n" + $add)
}

# --- Vendored skills in .claude/skills (managed) ------------------------------
# Copilot CLI and Claude Code both read project skills from .claude/skills.
# .relay-managed.json records which skill folders relay installed and a hash
# of their content, so relay never overwrites or deletes a skill it did not
# install or that was changed by hand.

# Hash of a skill folder; line endings are normalized so a git checkout with
# CRLF on Windows counts as unchanged.
function Get-SkillHash([string]$dir) {
    $sha = [System.Security.Cryptography.SHA256]::Create()
    $root = (Resolve-Path $dir).Path
    # Relative paths with '/' sorted ordinally: culture-aware sorting differs
    # between Windows and Linux (Windows ignores hyphens) and would change the hash.
    $rels = [string[]]@(Get-ChildItem $root -Recurse -File -Force | ForEach-Object {
        $_.FullName.Substring($root.Length).Replace('\', '/')
    })
    [Array]::Sort($rels, [StringComparer]::Ordinal)
    $lines = $rels | ForEach-Object {
        $text = [System.IO.File]::ReadAllText((Join-Path $root $_)) -replace "`r`n", "`n"
        "$_ " + [BitConverter]::ToString($sha.ComputeHash($utf8.GetBytes($text))).Replace('-', '')
    }
    return [BitConverter]::ToString($sha.ComputeHash($utf8.GetBytes(($lines -join "`n")))).Replace('-', '')
}

$skillsTarget = Join-Path $target '.claude/skills'
$managedPath = Join-Path $skillsTarget '.relay-managed.json'
$managed = [ordered]@{}
if (Test-Path $managedPath) {
    $json = [System.IO.File]::ReadAllText($managedPath, $utf8) | ConvertFrom-Json
    foreach ($prop in $json.skills.PSObject.Properties) { $managed[$prop.Name] = [string]$prop.Value }
}
$skipped = @()

function Save-Managed {
    if ($managed.Count -eq 0) {
        if (Test-Path $managedPath) { Remove-Item -Force $managedPath }
        return
    }
    $obj = [pscustomobject][ordered]@{
        note        = 'Skill folders installed by relay with the hash of their content. Do not edit.'
        hashVersion = 2
        commit      = $vendor.commit
        skills = [pscustomobject]$managed
    }
    Write-File '.claude/skills/.relay-managed.json' (($obj | ConvertTo-Json -Depth 5) + "`n")
}

if ($vendor) {
    $vendorHashes = @{}
    foreach ($name in @($vendor.skills)) {
        $from = Join-Path $vendorDir "skills/$name"
        if (Test-Path $from) { $vendorHashes[$name] = Get-SkillHash $from }
    }

    if ($skillsOn -and $skillsSource -eq 'vendored') {
        if (-not (Test-Path $skillsTarget)) { New-Item -ItemType Directory -Path $skillsTarget -Force | Out-Null }
        foreach ($name in $vendorHashes.Keys | Sort-Object) {
            $dest = Join-Path $skillsTarget $name
            if (Test-Path $dest) {
                $current = Get-SkillHash $dest
                $ours = $managed.Contains($name) -and $managed[$name] -eq $current
                $sameAsVendor = $current -eq $vendorHashes[$name]
                if (-not ($ours -or $sameAsVendor -or $ForceSkills)) {
                    if ($managed.Contains($name)) { $why = 'changed by hand since relay installed it' }
                    else { $why = 'not installed by relay' }
                    $skipped += "$name ($why)"
                    continue
                }
                Remove-Item -Recurse -Force $dest
            }
            Copy-Item -Recurse (Join-Path $vendorDir "skills/$name") $dest
            $managed[$name] = $vendorHashes[$name]
        }
        Copy-Item (Join-Path $vendorDir 'LICENSE') (Join-Path $skillsTarget 'LICENSE-mattpocock-skills') -Force
        $note = "# Skills`n`nSkills listed in .relay-managed.json are copied from $($vendor.source) " +
                "(commit $($vendor.commit), $($vendor.date)) by relay and are MIT licensed, " +
                "see LICENSE-mattpocock-skills. install.ps1 updates them only while they are unchanged; " +
                "your own skills in this folder are never touched. " +
                "Update relay's vendored copy with update-skills.ps1, then run install.ps1 again.`n"
        Write-File '.claude/skills/README-relay.md' $note
        Save-Managed
        Write-Host "  skills from commit $($vendor.commit.Substring(0, 7)) in .claude/skills"
    } else {
        # Remove only what relay installed and nobody changed.
        foreach ($name in @($managed.Keys)) {
            $dest = Join-Path $skillsTarget $name
            if (-not (Test-Path $dest)) { $managed.Remove($name); continue }
            if ((Get-SkillHash $dest) -eq $managed[$name] -or $ForceSkills) {
                Remove-Item -Recurse -Force $dest
                $managed.Remove($name)
                Write-Host "  removed .claude/skills/$name"
            } else {
                $skipped += "$name (changed by hand, kept)"
            }
        }
        Save-Managed
        if ($managed.Count -eq 0) {
            foreach ($f in @('LICENSE-mattpocock-skills', 'README-relay.md')) {
                if (Test-Path (Join-Path $skillsTarget $f)) { Remove-Item -Force (Join-Path $skillsTarget $f) }
            }
        }
    }

    if ($skipped.Count -gt 0) {
        Write-Host ""
        Write-Host "Skills left untouched (run with -ForceSkills to replace them):"
        foreach ($item in $skipped) { Write-Host "  $item" }
    }

    # The same skill in another location loads twice or shadows relay's copy.
    if ($skillsOn -and $skillsSource -eq 'vendored') {
        $userHome = $env:RELAY_USER_HOME
        if (-not $userHome) { $userHome = $HOME }
        $places = @(
            (Join-Path $target '.github/skills'), (Join-Path $target '.agents/skills'),
            (Join-Path $userHome '.claude/skills'), (Join-Path $userHome '.copilot/skills'), (Join-Path $userHome '.agents/skills')
        )
        $dupes = @()
        foreach ($name in $vendorHashes.Keys | Sort-Object) {
            foreach ($place in $places) {
                if (Test-Path (Join-Path $place "$name/SKILL.md")) { $dupes += "$name also in $place" }
            }
        }
        if ($dupes.Count -gt 0) {
            Write-Host ""
            Write-Host "Skills that exist more than once (they may load twice or take precedence):"
            foreach ($d in $dupes) { Write-Host "  $d" }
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
