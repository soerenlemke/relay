# relay - spec-driven agent workflow for git repositories.
#
#   research  ->  build  ->  review  ->  ship
#   (spec)        (one task   (checks     (commit, PR,
#                  in its      the diff)   merge)
#                  own worktree)
#
# Usage (from anywhere inside the repository):
#   .\scripts\relay.ps1 research "What should be built"   writes a spec
#   .\scripts\relay.ps1 run 001                           loop over all open tasks
#   .\scripts\relay.ps1 build 001 -Task 2                 single steps
#   .\scripts\relay.ps1 build 001 -Task 2 -Continue
#   .\scripts\relay.ps1 review 001 -Task 2
#   .\scripts\relay.ps1 review 001 -Task 2 -Continue
#   .\scripts\relay.ps1 ship 001 -Task 2 [-Merge] [-Yes]
#   .\scripts\relay.ps1 status                           specs, open tasks, worktrees
#   .\scripts\relay.ps1 doctor                           what works, what is missing
#   .\scripts\relay.ps1 retro                            improve the agent setup (skills)
#   .\scripts\relay.ps1 log [-Last 10]                    logged sessions and skills used
#   .\scripts\relay.ps1 check 001                          check a spec before building
#   add -Log to any agent command to log tool calls and skills for that run
#
# Configuration lives in relay.config.json at the repository root.
# Works with Windows PowerShell 5.1 and PowerShell 7.
param(
    [Parameter(Position = 0, Mandatory = $true)]
    [ValidateSet('research', 'build', 'review', 'ship', 'run', 'status', 'doctor', 'retro', 'log', 'check')]
    [string]$Command,

    # Spec number (e.g. 001), or the question for 'research'.
    [Parameter(Position = 1)]
    [string]$Target = '',

    [int]$Task = 0,
    [switch]$Continue,
    [switch]$Merge,
    [switch]$Yes,
    # Log tool calls and skills of the agent sessions in .relay/logs.
    [switch]$Log,
    # For 'log': how many sessions to show.
    [int]$Last = 10
)
$ErrorActionPreference = 'Stop'

# ---------------------------------------------------------------------------
# Configuration
# ---------------------------------------------------------------------------

# The repository is the one this script is installed in, wherever it is called from.
$root = (git -C $PSScriptRoot rev-parse --show-toplevel).Trim()
if ($LASTEXITCODE -ne 0) { throw "Not inside a git repository." }

$configPath = Join-Path $root 'relay.config.json'
if (-not (Test-Path $configPath)) { throw "relay.config.json not found in $root. Run install.ps1 first." }
$config = Get-Content $configPath -Raw -Encoding UTF8 | ConvertFrom-Json
# Filled in by install.ps1 with the relay commit it was installed from.
$relayVersion = 'dev'

$mainBranch = 'main'
if ($config.mainBranch) { $mainBranch = $config.mainBranch }
# Logging: on with -Log or "logging": { "enabled": true } in the config.
$logOn = [bool]$Log -or [bool]($config.logging -and $config.logging.enabled)
$logDir = $null
# Spec and task of the current command, used to name log sessions.
$script:ctxSpec = ''
$script:ctxTask = 0
$script:inRun = $false
$script:shipDone = $false
# From this review round on, run suggests shipping and a follow-up task.
$maxRounds = 3
if ($config.run -and $config.run.maxRounds) { $maxRounds = [int]$config.run.maxRounds }

# Skills are optional; configs without a "skills" section count as off.
$skillsOn = [bool]($config.skills -and $config.skills.enabled)
$logDir = Join-Path $root '.relay/logs'
$repoName = Split-Path $root -Leaf
$parent   = Split-Path $root -Parent

# GitHub Enterprise: the GitHub CLI wants a hostname, Copilot CLI a URL.
if ($config.github -and $config.github.host) {
    $env:GH_HOST = $config.github.host
    $env:COPILOT_GH_HOST = "https://$($config.github.host)"
}

# Extra environment variables, e.g. a shared build cache for all worktrees.
if ($config.env) {
    foreach ($prop in $config.env.PSObject.Properties) {
        $value = $prop.Value -replace '\{root\}', $root
        Set-Item -Path "env:$($prop.Name)" -Value $value
    }
}

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

function Get-SpecFile([string]$spec) {
    if (-not $spec) { throw "Spec number missing, e.g. 001." }
    $file = Get-ChildItem (Join-Path $root 'docs/specs') -Filter "$spec-*.md" | Select-Object -First 1
    if (-not $file) { throw "No spec found: docs/specs/$spec-*.md" }
    return $file
}

function Get-Branch($specFile, [int]$task) { return "feature/$($specFile.BaseName)-task$task" }

function Get-Worktree([string]$spec, [int]$task) { return Join-Path $parent "$repoName-$spec-t$task" }

function Update-Main {
    $current = (git -C $root branch --show-current).Trim()
    if ($current -ne $mainBranch) { throw "Main folder must be on '$mainBranch' (currently '$current')." }
    # Spec edits in the main folder (e.g. boxes ticked in the wrong place)
    # block the pull or get lost; say what to do instead of a bare git error.
    $specChanges = @(git -C $root status --porcelain -- docs/specs | Where-Object { $_ -match '^( M|M |MM)' } |
                     ForEach-Object { $_.Substring(3) })
    if ($specChanges.Count -gt 0) {
        throw ("The main folder has uncommitted spec changes: $($specChanges -join ', ').`n" +
               "Acceptance boxes belong in the task's worktree. To keep the changes: git stash; git pull; git stash pop; then commit and push. " +
               "To drop them: git checkout -- $($specChanges -join ' ')")
    }
    git -C $root pull --ff-only | Out-Host
    if ($LASTEXITCODE -ne 0) { throw "git pull failed. Resolve it in the main folder first." }
}

# Returns the number of the first unticked task in the spec on main, or 0.
function Get-NextTask([string]$spec) {
    Update-Main
    $file = Get-SpecFile $spec
    $match = Select-String -Path $file.FullName -Encoding UTF8 -Pattern '^### \[ \] Task (\d+)' | Select-Object -First 1
    if ($match) { return [int]$match.Matches[0].Groups[1].Value }
    return 0
}

function Join-Rules([string[]]$rules) { return ($rules | Where-Object { $_ }) -join ', ' }

# Tool permissions for Copilot CLI. Claude Code gets the equivalent rules from
# .claude/settings.json and the agent definitions.
# Tools Copilot should not even see. run_dynamic_workflow made small models
# loop on no-op calls. Override with "copilot": { "excludedTools": [...] }.
function Get-CopilotExcluded {
    $tools = @('run_dynamic_workflow')
    if ($config.copilot -and $null -ne $config.copilot.excludedTools) { $tools = @($config.copilot.excludedTools) }
    if ($tools.Count -eq 0) { return @() }
    return @("--excluded-tools=$($tools -join ',')")
}

function Get-CopilotPermissions([string]$role) {
    $shell   = @($config.shellAllow | ForEach-Object { "shell($($_):*)" })
    $gitRead = @('shell(git status)', 'shell(git diff)', 'shell(git log)', 'shell(git branch)')
    $deny    = @('shell(git commit)', 'shell(git push)', 'shell(git merge)', 'shell(git rebase)', 'shell(git reset)')
    switch ($role) {
        # Research may write docs, but every write is confirmed by the human.
        'research' { return @{ allow = Join-Rules @('read');                         deny = Join-Rules $deny } }
        'build'    { return @{ allow = Join-Rules (@('read', 'write') + $shell + $gitRead); deny = Join-Rules $deny } }
        'review'   { return @{ allow = Join-Rules (@('read') + $shell + $gitRead);    deny = Join-Rules ($deny + @('write')) } }
    }
}

# ---------------------------------------------------------------------------
# Logging
# ---------------------------------------------------------------------------

function Add-LogRecord([string]$file, $record) {
    if (-not (Test-Path $logDir)) { New-Item -ItemType Directory -Path $logDir -Force | Out-Null }
    $line = ($record | ConvertTo-Json -Compress -Depth 5) + "`n"
    [System.IO.File]::AppendAllText((Join-Path $logDir $file), $line, (New-Object System.Text.UTF8Encoding $false))
}

# Starts logging for one agent session: names it, puts the tool-call hook into
# .claude/settings.local.json of the working folder (Claude Code and Copilot
# CLI both read that file) and records the start. Returns $null when logging
# is off. Stop-AgentLog restores the settings file exactly as it was.
function Start-AgentLog([string]$label, [string]$role, [string]$workdir, [bool]$resume = $false) {
    if (-not $logOn) { return $null }
    $id = "$(Get-Date -Format 'yyyyMMdd-HHmmss')-$label"
    if ($script:ctxSpec) { $id += "-$($script:ctxSpec)-t$($script:ctxTask)" }
    $env:RELAY_LOG_DIR = $logDir
    $env:RELAY_SESSION = $id

    $settingsDir = Join-Path $workdir '.claude'
    $settingsPath = Join-Path $settingsDir 'settings.local.json'
    $original = $null
    if (Test-Path $settingsPath) { $original = [System.IO.File]::ReadAllText($settingsPath) }
    $settings = New-Object PSObject
    if ($original) { $settings = $original | ConvertFrom-Json }

    $psExe = 'pwsh'
    if ($PSVersionTable.PSEdition -eq 'Desktop') { $psExe = 'powershell' }
    $hookPath = Join-Path $root 'scripts/relay-hook.ps1'
    $entry = [pscustomobject][ordered]@{
        matcher = ''
        hooks   = @([pscustomobject][ordered]@{ type = 'command'; command = "$psExe -NoProfile -ExecutionPolicy Bypass -File `"$hookPath`"" })
    }
    if (-not $settings.hooks) { $settings | Add-Member -NotePropertyName hooks -NotePropertyValue (New-Object PSObject) -Force }
    # PreToolUse sees every call; PostToolUse would miss failed ones.
    $pre = @()
    if ($settings.hooks.PreToolUse) { $pre = @($settings.hooks.PreToolUse) }
    $settings.hooks | Add-Member -NotePropertyName PreToolUse -NotePropertyValue (@($pre) + $entry) -Force
    if (-not (Test-Path $settingsDir)) { New-Item -ItemType Directory -Path $settingsDir -Force | Out-Null }
    [System.IO.File]::WriteAllText($settingsPath, ($settings | ConvertTo-Json -Depth 10), (New-Object System.Text.UTF8Encoding $false))

    $cfg = $config.roles.$role
    Add-LogRecord 'sessions.jsonl' ([pscustomobject][ordered]@{
        event = 'start'; session = $id; label = $label; role = $role
        provider = $cfg.provider; model = $cfg.model; workdir = $workdir
        spec = $script:ctxSpec; task = $script:ctxTask; resume = $resume; time = (Get-Date).ToString('o')
    })
    Write-Host "Logging this session as $id"
    return @{ id = $id; settingsPath = $settingsPath; original = $original; start = Get-Date }
}

function Stop-AgentLog($log, $exitCode) {
    if (-not $log) { return }
    if ($null -eq $log.original) {
        if (Test-Path $log.settingsPath) { Remove-Item -Force $log.settingsPath }
    } else {
        [System.IO.File]::WriteAllText($log.settingsPath, $log.original)
    }
    Add-LogRecord 'sessions.jsonl' ([pscustomobject][ordered]@{
        event = 'end'; session = $log.id; exitCode = $exitCode
        seconds = [int]((Get-Date) - $log.start).TotalSeconds; time = (Get-Date).ToString('o')
    })
    Remove-Item env:RELAY_SESSION -ErrorAction SilentlyContinue
    Remove-Item env:RELAY_LOG_DIR -ErrorAction SilentlyContinue
}

function Get-TranscriptArgs($log, [string]$provider) {
    # Copilot CLI writes the whole session as Markdown; Claude Code keeps its
    # own transcript, whose path the hook records.
    if ($log -and $provider -eq 'copilot') { return @('--share', (Join-Path $logDir "$($log.id).md")) }
    return @()
}

# Starts the agent for a role with the provider and model from the config.
# Returns when the human ends the session (/exit).
# $agentName '' starts the tool without a relay agent (used by retro).
function Invoke-Agent([string]$role, [string]$workdir, [string]$prompt, [bool]$resume, [string]$agentName = $role, [string]$label = '', [string]$modelOverride = '') {
    if (-not $label) { $label = $role }
    $cfg = $config.roles.$role
    if (-not $cfg) { throw "Role '$role' missing in relay.config.json." }
    $model = $cfg.model
    if ($modelOverride) { $model = $modelOverride }

    if ($cfg.provider -eq 'copilot') {
        $perm = Get-CopilotPermissions $role
        $cliArgs = @("--allow-tool=$($perm.allow)", "--deny-tool=$($perm.deny)") + @(Get-CopilotExcluded)
        if ($agentName) { $cliArgs = @("--agent=$agentName") + $cliArgs }
        if ($model -and $model -ne 'auto') { $cliArgs += "--model=$model" }
        if ($resume) { $cliArgs = @('--continue') + $cliArgs }
        elseif ($prompt) { $cliArgs += @('-i', $prompt) }
        $exe = 'copilot'
    } elseif ($cfg.provider -eq 'claude') {
        $cliArgs = @()
        if ($agentName) { $cliArgs += @('--agent', $agentName) }
        if ($model -and $model -ne 'auto') { $cliArgs += @('--model', $model) }
        if ($role -eq 'build') { $cliArgs += @('--permission-mode', 'acceptEdits') }
        if ($resume) { $cliArgs += '--continue' }
        if ($prompt) { $cliArgs += $prompt }
        $exe = 'claude'
    } else {
        throw "Unknown provider '$($cfg.provider)' for role '$role'. Use 'copilot' or 'claude'."
    }

    $agentLog = Start-AgentLog $label $role $workdir $resume
    $cliArgs += @(Get-TranscriptArgs $agentLog $cfg.provider)

    Write-Host ""
    Write-Host "[$role] $exe in $workdir"
    Write-Host "Type /exit when you are done."
    Write-Host ""
    Push-Location $workdir
    $global:LASTEXITCODE = 0
    try { & $exe @cliArgs } finally {
        Pop-Location
        Stop-AgentLog $agentLog $LASTEXITCODE
    }
}


# Runs a native command and returns its exit code and output without letting
# stderr turn into a terminating error (Windows PowerShell 5.1 does that).
function Invoke-Quiet([string]$exe, [string[]]$arguments) {
    $old = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    $global:LASTEXITCODE = 0
    try {
        $out = & $exe @arguments 2>&1 | ForEach-Object { "$_" }
        $code = $LASTEXITCODE
    } catch {
        $out = "$_"
        $code = 1
    } finally {
        $ErrorActionPreference = $old
    }
    return @{ code = $code; output = (@($out) -join "`n") }
}

# Hash of a skill folder with normalized line endings (same as install.ps1).
function Get-SkillHash([string]$dir) {
    $utf8 = New-Object System.Text.UTF8Encoding $false
    $sha = [System.Security.Cryptography.SHA256]::Create()
    $base = (Resolve-Path $dir).Path
    # Relative paths with '/' sorted ordinally: culture-aware sorting differs
    # between Windows and Linux (Windows ignores hyphens) and would change the hash.
    $rels = [string[]]@(Get-ChildItem $base -Recurse -File -Force | ForEach-Object {
        $_.FullName.Substring($base.Length).Replace('\', '/')
    })
    [Array]::Sort($rels, [StringComparer]::Ordinal)
    $lines = $rels | ForEach-Object {
        $text = [System.IO.File]::ReadAllText((Join-Path $base $_)) -replace "`r`n", "`n"
        "$_ " + [BitConverter]::ToString($sha.ComputeHash($utf8.GetBytes($text))).Replace('-', '')
    }
    return [BitConverter]::ToString($sha.ComputeHash($utf8.GetBytes(($lines -join "`n")))).Replace('-', '')
}

# Runs one prompt non-interactively with the tool and model of a role, without
# a relay agent persona. Used for small jobs such as writing a PR body.
function Invoke-AgentOnce([string]$role, [string]$workdir, [string]$prompt, [string]$label = 'once', [bool]$resume = $false) {
    $cfg = $config.roles.$role
    $model = $cfg.model
    if ($cfg.provider -eq 'copilot') {
        $perm = Get-CopilotPermissions 'build'
        $cliArgs = @('-p', $prompt, "--allow-tool=$($perm.allow)", "--deny-tool=$($perm.deny)") + @(Get-CopilotExcluded)
        if ($model -and $model -ne 'auto') { $cliArgs += "--model=$model" }
        $exe = 'copilot'
    } else {
        $cliArgs = @('-p', $prompt, '--permission-mode', 'acceptEdits')
        if ($model -and $model -ne 'auto') { $cliArgs += @('--model', $model) }
        $exe = 'claude'
    }
    # Continue the last session in this folder, e.g. to reuse a review.
    if ($resume) { $cliArgs = @('--continue') + $cliArgs }
    $agentLog = Start-AgentLog $label $role $workdir $resume
    $cliArgs += @(Get-TranscriptArgs $agentLog $cfg.provider)
    $result = $null
    Push-Location $workdir
    try { $result = Invoke-Quiet $exe $cliArgs } finally {
        Pop-Location
        $code = 1
        if ($result) { $code = $result.code }
        Stop-AgentLog $agentLog $code
    }
    return $result
}

# Writes a PR body with the pr skill. Returns the file path, or '' when the
# agent did not produce one (then a plain body is used).
function New-PrBody([string]$worktree, [string]$specName, [int]$task) {
    if (-not ($skillsOn -and $config.skills.prBody)) { return '' }
    $relative = 'docs/.relay-pr-body.md'
    $file = Join-Path $worktree $relative
    Write-Host "Writing the pull request body with the pr skill..."
    $prompt = "Write the pull request body for the changes on this branch compared to $mainBranch " +
              "(task $task of docs/specs/$specName). Use the pr skill if it is available. " +
              "Write only the body as Markdown to $relative and do not change any other file. " +
              "Run each command on its own, without chaining commands."
    $result = Invoke-AgentOnce 'review' $worktree $prompt 'prbody'
    if ((Test-Path $file) -and ((Get-Item -Force $file).Length -gt 0)) {
        if ($config.PSObject.Properties.Name -contains 'attribution' -and $config.attribution -eq $false) {
            # "attribution": false means no tool credits, whatever the agent wrote.
            $body = [System.IO.File]::ReadAllText($file) -split "`r?`n" |
                Where-Object { $_ -notmatch 'Generated with \[?Claude Code|^\s*Co-Authored-By:|^\s*https://claude\.ai/code/' }
            [System.IO.File]::WriteAllText($file, (($body -join "`n").TrimEnd() + "`n"), (New-Object System.Text.UTF8Encoding $false))
        }
        return $file
    }
    Write-Host "No PR body was written (exit code $($result.code)); using a plain body."
    return ''
}

# ---------------------------------------------------------------------------
# Commands
# ---------------------------------------------------------------------------

# Asks the review agent (its last session in the worktree) to copy the feedback
# part of its review to .relay/feedback.md. Returns the path, or '' if there
# is none (then the human pastes the feedback by hand).
function Save-ReviewFeedback([string]$worktree) {
    $relative = '.relay/feedback.md'
    $file = Join-Path $worktree $relative
    if (Test-Path $file) { Remove-Item -Force $file }
    $dir = Split-Path $file -Parent
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    Write-Host "Handing the review feedback to the build agent..."
    $prompt = "Copy the 'Feedback for the build agent' part of your last review, unchanged, to $relative. " +
              "The folder already exists: write the file in one step with your file write tool, without mkdir. " +
              "If the review has no such part, write nothing. Do not change any other file."
    $result = Invoke-AgentOnce 'review' $worktree $prompt 'feedback' $true
    if ((Test-Path $file) -and ((Get-Item -Force $file).Length -gt 0)) { return $file }
    Write-Host "Could not save the feedback (exit code $($result.code))."
    return ''
}

# Optional model per task: "- **Model:** strong" uses the review role's model
# (relay's strong model) when both roles use the same provider; any other
# value is passed to the build CLI as it is. Returns '' for the configured model.
function Get-TaskModel($specFile, [int]$task) {
    $value = ''
    $inTask = $false
    foreach ($line in (Get-Content $specFile.FullName -Encoding UTF8)) {
        if ($line -match '^### ') { $inTask = ($line -match "^### \[( |x)\] Task $task\b"); continue }
        if ($line -match '^## ') { $inTask = $false; continue }
        if ($inTask -and $line -match '^\s*- \*\*Model:\*\*\s*`?([^`\s]+)`?') { $value = $Matches[1]; break }
    }
    if (-not $value) { return '' }
    if ($value -ne 'strong') { return $value }
    $buildCfg = $config.roles.build; $reviewCfg = $config.roles.review
    if ($reviewCfg -and $reviewCfg.provider -eq $buildCfg.provider -and $reviewCfg.model -and $reviewCfg.model -ne 'auto') {
        return [string]$reviewCfg.model
    }
    Write-Host "Task $task asks for a strong model, but the review role uses another provider or 'auto'. Using the build model."
    return ''
}

# Starts a build session that applies the saved review feedback, then removes
# the file so it is never committed.
function Invoke-RelayFeedback([string]$spec, [int]$task, [string]$file) {
    $script:ctxSpec = $spec; $script:ctxTask = $task
    $specFile = Get-SpecFile $spec
    $worktree = Get-Worktree $spec $task
    $prompt = "Apply the review feedback in .relay/feedback.md to task $task of docs/specs/$($specFile.Name). " +
              "The earlier work is already in this worktree (see git diff and git status)." +
              $(if ($skillsOn) { " Use the tdd skill for the fixes: a failing test first for each one." } else { '' }) +
              (Get-RunHint 'build')
    try { Invoke-Agent 'build' $worktree $prompt $false 'build' '' (Get-TaskModel $specFile $task) } finally {
        if (Test-Path $file) { Remove-Item -Force $file }
    }
}

# In 'run', tells the agent what the human does next, so it shows up at the
# end of the session and not only before it.
function Get-RunHint([string]$role) {
    if (-not $script:inRun) { return '' }
    if ($role -eq 'build') { return " When you are done, end with: 'Next: type /exit to start the review.'" }
    return " End your answer with this line: 'Next: type /exit, then choose s (ship), f (send this feedback to the build agent) or q (quit).'"
}

function Invoke-RelayResearch {
    Invoke-Agent 'research' $root $Target $false
    Write-Host ""
    Write-Host "Next: read the spec in docs/specs/, set '**Status:** approved', commit and push."
    Write-Host "Then: .\scripts\relay.ps1 run <spec number>"
}

function Invoke-RelayBuild([string]$spec, [int]$task, [bool]$resume) {
    $script:ctxSpec = $spec; $script:ctxTask = $task
    $specFile = Get-SpecFile $spec
    $worktree = Get-Worktree $spec $task
    $branch   = Get-Branch $specFile $task

    if ($resume) {
        if (-not (Test-Path $worktree)) { throw "No worktree $worktree." }
        Write-Host ""
        Write-Host ">>> Paste the 'Feedback for the build agent' part of the review into the build agent. <<<"
        Invoke-Agent 'build' $worktree '' $true 'build' '' (Get-TaskModel $specFile $task)
        return
    }

    Update-Main
    if (-not (Select-String -Path $specFile.FullName -Pattern '\*\*Status:\*\*\s*(approved|in progress)' -Quiet)) {
        throw "Spec $($specFile.Name) is not approved. Set '**Status:** approved' and commit it."
    }
    if (git -C $root status --porcelain -- "docs/specs/$($specFile.Name)") {
        throw "Spec $($specFile.Name) has uncommitted changes. Commit it first."
    }
    if (Select-String -Path $specFile.FullName -Pattern "^### \[x\] Task $task\b" -Quiet) {
        throw "Task $task of $($specFile.Name) is already done on $mainBranch."
    }

    if (Test-Path $worktree) {
        Write-Host "Using existing worktree $worktree"
    } else {
        git -C $root show-ref --verify --quiet "refs/heads/$branch"
        if ($LASTEXITCODE -eq 0) { git -C $root worktree add $worktree $branch }
        else { git -C $root worktree add $worktree -b $branch }
        if ($LASTEXITCODE -ne 0) { throw "git worktree add failed." }
    }

    $prompt = "Implement task $task of docs/specs/$($specFile.Name)." + (Get-RunHint 'build')
    Invoke-Agent 'build' $worktree $prompt $false 'build' '' (Get-TaskModel $specFile $task)
}

function Invoke-RelayReview([string]$spec, [int]$task, [bool]$resume) {
    $script:ctxSpec = $spec; $script:ctxTask = $task
    $specFile = Get-SpecFile $spec
    $worktree = Get-Worktree $spec $task
    if (-not (Test-Path $worktree)) { throw "No worktree $worktree. Run build first." }
    if ($resume) {
        Invoke-Agent 'review' $worktree ('The build agent applied the feedback. Check again.' + (Get-RunHint 'review')) $true
    } else {
        Invoke-Agent 'review' $worktree ("Review task $task of docs/specs/$($specFile.Name)." + (Get-RunHint 'review')) $false
    }
}

# Returns the unticked "- [ ]" lines of one task section of a spec.
function Get-OpenAcceptance([string]$specPath, [int]$task) {
    $inTask = $false
    foreach ($line in (Get-Content $specPath -Encoding UTF8)) {
        if ($line -match '^### ') { $inTask = ($line -match "^### \[.\] Task $task\b"); continue }
        if ($line -match '^## ') { $inTask = $false; continue }
        if ($inTask -and $line -match '^\s*- \[ \]\s*(.+)$') { $Matches[1].Trim() }
    }
}

# Before the ship/feedback choice: shows acceptance items that are still open
# in the worktree's spec, usually manual checks for the human.
function Show-OpenAcceptance([string]$spec, [int]$task) {
    $specFile = Get-SpecFile $spec
    $wtSpec = Join-Path (Get-Worktree $spec $task) "docs/specs/$($specFile.Name)"
    if (-not (Test-Path $wtSpec)) { return }
    $untouched = @(Get-UntouchedFiles $wtSpec $task (Get-Worktree $spec $task))
    if ($untouched.Count -gt 0) {
        Write-Host ""
        Write-Host "Files listed for task $task but not changed: $($untouched -join ', ')"
    }
    $open = @(Get-OpenAcceptance $wtSpec $task)
    if ($open.Count -eq 0) { return }
    Write-Host ""
    Write-Host "Open acceptance items for task ${task}:"
    $open | ForEach-Object { Write-Host "  - $_" }
    Write-Host "Check them, then tick them in $wtSpec before you ship."
}

# Paths listed under **Files:** of a task that the worktree did not touch.
# A ticked task without changes to its files is usually not really done.
function Get-UntouchedFiles([string]$specPath, [int]$task, [string]$worktree) {
    $inTask = $false; $filesText = ''; $inFiles = $false
    foreach ($line in (Get-Content $specPath -Encoding UTF8)) {
        if ($line -match '^### ') { $inTask = ($line -match "^### \[.\] Task $task\b"); continue }
        if ($line -match '^## ') { $inTask = $false; continue }
        if (-not $inTask) { continue }
        if ($line -match '^\s*- \*\*Files:\*\*') { $inFiles = $true }
        elseif ($line -match '^\s*- \*\*') { $inFiles = $false }
        if ($inFiles) { $filesText += " $line" }
    }
    $listed = @([regex]::Matches($filesText, '`([^`]+)`') | ForEach-Object { $_.Groups[1].Value.Trim() } |
                Where-Object { $_ -and $_ -notmatch '[*?]' })
    if ($listed.Count -eq 0) { return @() }

    $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    $changed = @(git -C $worktree diff --name-only "$mainBranch...HEAD" 2>$null) +
               @(git -C $worktree status --porcelain --untracked-files=all 2>$null | ForEach-Object { $_.Substring(3) })
    $ErrorActionPreference = $old
    $changed = @($changed | Where-Object { $_ } | ForEach-Object { ($_ -replace '^"|"$', '').Replace('\', '/') })
    return @($listed | Where-Object {
        $path = $_.TrimEnd('/').Replace('\', '/')
        -not ($changed | Where-Object { $_ -eq $path -or $_.StartsWith("$path/") })
    })
}

function Invoke-RelayShip([string]$spec, [int]$task, [bool]$merge, [bool]$yes) {
    $script:ctxSpec = $spec; $script:ctxTask = $task
    $script:shipDone = $false
    $specFile = Get-SpecFile $spec
    $worktree = Get-Worktree $spec $task
    $branch   = Get-Branch $specFile $task
    if (-not (Test-Path $worktree)) { throw "No worktree $worktree." }

    $hasGh = [bool](Get-Command gh -ErrorAction SilentlyContinue)
    if ($merge -and -not $hasGh) { throw "-Merge needs the GitHub CLI: winget install GitHub.cli, then gh auth login" }

    # The commit message comes from the task heading. The build agent ticks it
    # when it is done, so an unticked task means the work is not finished.
    $wtSpec  = Join-Path $worktree "docs/specs/$($specFile.Name)"
    $heading = Select-String -Path $wtSpec -Encoding UTF8 -Pattern "^### \[(.)\] Task $task\s+\S\s+(.+)$" | Select-Object -First 1
    if (-not $heading) { throw "Task $task not found in $($specFile.Name)." }
    if ($heading.Matches[0].Groups[1].Value -ne 'x') { throw "Task $task is not ticked in the spec. Is the build agent done?" }
    $message = "feat: $($heading.Matches[0].Groups[2].Value.Trim()) (spec $spec, task $task)"

    # Files the task lists but nobody touched: ticked does not mean done.
    $untouched = @(Get-UntouchedFiles $wtSpec $task $worktree)
    if ($untouched.Count -gt 0) {
        Write-Host ""
        Write-Host "Task $task lists files that were not changed:"
        $untouched | ForEach-Object { Write-Host "  $_" }
        if (-not $Yes) {
            $answer = Read-Host "Ship anyway? [y/N]"
            if ($answer -ne 'y') { Write-Host 'Not shipped.'; return }
        }
    }

    # Open acceptance boxes usually mean a manual check was not done yet.
    $open = @(Get-OpenAcceptance $wtSpec $task)
    if ($open.Count -gt 0) {
        Write-Host ""
        Write-Host "Task $task still has open acceptance items:"
        $open | ForEach-Object { Write-Host "  $_" }
        Write-Host "Tick them in $wtSpec (in the worktree, not the main folder) once they are done."
        if (-not $Yes) {
            $answer = Read-Host "Ship anyway? [y/N]"
            if ($answer -ne 'y') { Write-Host 'Not shipped.'; return }
        }
    }

    Push-Location $worktree
    try {
        $current = (git branch --show-current).Trim()
        if ($current -ne $branch) { throw "Worktree is on '$current', expected '$branch'." }

        # relay's own scratch files never go into a commit.
        $scratch = Join-Path (Get-Location) '.relay/feedback.md'
        if (Test-Path $scratch) { Remove-Item -Force $scratch }
        Write-Host ""
        git status --short
        Write-Host ""
        Write-Host "Branch:  $branch"
        Write-Host "Message: $message"
        if (-not $yes) {
            $answer = Read-Host "Commit and push? [y/N]"
            if ($answer -ne 'y') { Write-Host 'Aborted.'; return }
        }

        if (git status --porcelain) {
            git add -A
            git commit -m $message
            if ($LASTEXITCODE -ne 0) { throw "git commit failed." }
        }
        git push -u origin HEAD
        if ($LASTEXITCODE -ne 0) { throw "git push failed." }
        $script:shipDone = $true

        $prDone = $false
        if ($hasGh) {
            $existing = gh pr list --head $branch --state all --json number --jq 'length'
            if ($LASTEXITCODE -ne 0) {
                Write-Host "GitHub CLI could not list pull requests (not logged in to this host?)."
            } elseif ($existing -eq '0') {
                $bodyFile = New-PrBody $worktree $specFile.Name $task
                if ($bodyFile) {
                    gh pr create --base $mainBranch --head $branch --title $message --body-file $bodyFile
                    $createCode = $LASTEXITCODE
                    Remove-Item $bodyFile -Force
                } else {
                    gh pr create --base $mainBranch --head $branch --title $message --body "Implements task $task of docs/specs/$($specFile.Name)."
                    $createCode = $LASTEXITCODE
                }
                if ($createCode -ne 0) { throw "gh pr create failed." }
                $prDone = $true
            } else {
                Write-Host "Pull request for $branch already exists."
                $prDone = $true
            }
        }
        if (-not $prDone) {
            if ($merge) { throw "Cannot merge without a working GitHub CLI. Run: gh auth login" }
            $remote = (git remote get-url origin).Trim() -replace '\.git$', ''
            Write-Host "Open the pull request: $remote/compare/$mainBranch...$($branch)?expand=1"
        }
    } finally {
        Pop-Location
    }

    if ($merge) {
        gh pr merge $branch --merge
        if ($LASTEXITCODE -ne 0) { throw "gh pr merge failed." }
        git -C $root pull --ff-only | Out-Host
        git -C $root worktree remove $worktree
        git -C $root branch -D $branch
        git -C $root push origin --delete $branch
        Write-Host "Merged and cleaned up."
    }
}


function Invoke-RelayStatus {
    Write-Host ""
    Write-Host "Specs ($('docs/specs')):"
    $files = @(Get-ChildItem (Join-Path $root 'docs/specs') -Filter '*.md' -ErrorAction SilentlyContinue |
               Where-Object { $_.Name -match '^\d+-' } | Sort-Object Name)
    if ($files.Count -eq 0) { Write-Host "  none yet. Start with: .\scripts\relay.ps1 research `"...`"" }
    foreach ($file in $files) {
        $lines  = Get-Content $file.FullName -Encoding UTF8
        $status = 'unknown'
        $statusLine = $lines | Where-Object { $_ -match '^\*\*Status:\*\*\s*(.+)$' } | Select-Object -First 1
        if ($statusLine -match '^\*\*Status:\*\*\s*(.+)$') { $status = $Matches[1].Trim() }
        $tasks = @($lines | Where-Object { $_ -match '^### \[(.)\] Task \d+' })
        $done  = @($tasks | Where-Object { $_ -match '^### \[x\]' }).Count
        $next  = $lines | Where-Object { $_ -match '^### \[ \] Task (\d+)' } | Select-Object -First 1
        $nextText = 'all done'
        if ($next -match '^### \[ \] Task (\d+)') { $nextText = "next: task $($Matches[1])" }
        Write-Host ("  {0,-40} {1,-12} {2}/{3} done, {4}" -f $file.BaseName, $status, $done, $tasks.Count, $nextText)
    }

    Write-Host ""
    Write-Host "Task worktrees:"
    $found = $false
    $path = ''
    foreach ($line in (git -C $root worktree list --porcelain)) {
        if ($line -match '^worktree (.+)$') { $path = $Matches[1] }
        elseif ($line -match '^branch refs/heads/(feature/.+)$') {
            Write-Host "  $path  [$($Matches[1])]"
            $found = $true
        }
    }
    if (-not $found) { Write-Host "  none" }
}

# Checks what relay needs (FAIL) and what is optional (WARN). Returns $true
# when nothing required is missing.
function Invoke-RelayDoctor {
    $script:fails = 0
    function Report([string]$level, [string]$text) {
        Write-Host ("  {0,-5} {1}" -f $level, $text)
        if ($level -eq 'FAIL') { $script:fails++ }
    }

    Write-Host ""
    Write-Host "relay doctor for $root"
    Report 'ok' "relay $relayVersion, PowerShell $($PSVersionTable.PSVersion)"
    Report 'ok' "git, relay.config.json"

    if (git -C $root remote) { Report 'ok' 'git remote origin' }
    else { Report 'WARN' 'no git remote: ship cannot push' }

    $providers = @($config.roles.PSObject.Properties | ForEach-Object { $_.Value.provider } | Select-Object -Unique)
    foreach ($p in $providers) {
        $roles = ($config.roles.PSObject.Properties | Where-Object { $_.Value.provider -eq $p } | ForEach-Object { $_.Name }) -join ', '
        if (Get-Command $p -ErrorAction SilentlyContinue) { Report 'ok' "$p (for $roles)" }
        else { Report 'FAIL' "$p not found, needed for $roles. Install it or change the role's provider." }
    }

    if (Get-Command gh -ErrorAction SilentlyContinue) {
        $auth = Invoke-Quiet 'gh' @('auth', 'status')
        if ($auth.code -eq 0) { Report 'ok' 'GitHub CLI logged in (pull requests, -Merge)' }
        else { Report 'WARN' 'GitHub CLI not logged in: ship prints a PR link, -Merge unavailable. Run: gh auth login' }
    } else {
        Report 'WARN' 'GitHub CLI not installed: ship prints a PR link, -Merge unavailable'
    }
    if ($config.github -and $config.github.host) { Report 'ok' "GitHub host $($config.github.host)" }

    foreach ($name in @('format', 'lint', 'test')) {
        $cmd = [string]$config.commands.$name
        $first = ($cmd -split '\s+')[0]
        if (-not $cmd -or $cmd -like 'echo *') { Report 'WARN' "commands.$name is not set" }
        elseif (Get-Command $first -ErrorAction SilentlyContinue) { Report 'ok' "commands.$name ($first)" }
        else { Report 'WARN' "commands.$name uses '$first', which is not on PATH here" }
    }

    if ($skillsOn) {
        $source = 'vendored'
        if ($config.skills.source) { $source = [string]$config.skills.source }
        $pluginFound = @()
        foreach ($p in $providers) {
            if (-not (Get-Command $p -ErrorAction SilentlyContinue)) { continue }
            $list = Invoke-Quiet $p @('plugin', 'list')
            if ($list.output -match 'mattpocock') { $pluginFound += $p }
            elseif ($source -eq 'plugin' -and $list.code -eq 0) { Report 'WARN' "skills plugin not installed for $p (optional). See README: Skills" }
            elseif ($source -eq 'plugin') { Report 'WARN' "could not check the skills plugin for $p (optional)" }
        }
        if ($source -eq 'vendored') {
            $managedPath = Join-Path $root '.claude/skills/.relay-managed.json'
            if (Test-Path $managedPath) {
                $manifest = Get-Content $managedPath -Raw -Encoding UTF8 | ConvertFrom-Json
                $managed = $manifest.skills.PSObject.Properties
                Report 'ok' "skills vendored in .claude/skills ($(@($managed).Count) managed by relay)"
                if ([int]$manifest.hashVersion -lt 2) {
                    # Hashes from older relay versions depended on the platform's sort order.
                    Report 'WARN' 'skill list from an older relay version: run install.ps1 again to refresh it'
                } else {
                    $changed = @($managed | Where-Object {
                        $dir = Join-Path $root ".claude/skills/$($_.Name)"
                        -not (Test-Path $dir) -or (Get-SkillHash $dir) -ne $_.Value
                    } | ForEach-Object { $_.Name })
                    if ($changed.Count -gt 0) { Report 'WARN' "skills changed by hand or missing, install.ps1 will not update them: $($changed -join ', ')" }
                }
                $userHome = $env:RELAY_USER_HOME
                if (-not $userHome) { $userHome = $HOME }
                $places = @((Join-Path $root '.github/skills'), (Join-Path $root '.agents/skills'),
                            (Join-Path $userHome '.claude/skills'), (Join-Path $userHome '.copilot/skills'), (Join-Path $userHome '.agents/skills'))
                foreach ($m in $managed) {
                    foreach ($place in $places) {
                        if (Test-Path (Join-Path $place "$($m.Name)/SKILL.md")) { Report 'WARN' "skill $($m.Name) also in $place (loads twice or takes precedence)" }
                    }
                }
            } else {
                Report 'WARN' 'skills enabled but not installed in .claude/skills: run install.ps1 again'
            }
            foreach ($p in $pluginFound) { Report 'WARN' "skills plugin also installed for ${p}: skills load twice. Uninstall the plugin or set skills.source to plugin" }
        } else {
            foreach ($p in $pluginFound) { Report 'ok' "skills plugin installed for $p" }
        }
    } else {
        Report 'info' 'skills disabled in relay.config.json'
    }

    if ($skillsOn) {
        # Claude agents with a tool list need the Skill tool to load skills.
        $blocked = @()
        foreach ($agentRole in @('research', 'build', 'review')) {
            $agentFile = Join-Path $root ".claude/agents/$agentRole.md"
            if (-not (Test-Path $agentFile)) { continue }
            $toolsLine = Get-Content $agentFile -Encoding UTF8 | Where-Object { $_ -match '^tools:' } | Select-Object -First 1
            if ($toolsLine -and $toolsLine -notmatch '\bSkill\b') { $blocked += $agentRole }
        }
        if ($blocked.Count -gt 0) { Report 'WARN' "claude agents cannot load skills (no Skill tool): $($blocked -join ', '). Run install.ps1 again" }
    }

    if ($logOn) { Report 'info' 'logging on: sessions and skills in .relay/logs (relay.ps1 log)' }
    else { Report 'info' 'logging off: add -Log to a command or set logging.enabled' }

    Write-Host ""
    if ($script:fails -eq 0) { Write-Host "Ready."; return $true }
    Write-Host "$($script:fails) required item(s) missing."
    return $false
}

function Invoke-RelayRetro {
    if (-not $skillsOn) { throw "relay retro needs skills. Enable them in relay.config.json (skills.enabled)." }
    $provider = $config.roles.review.provider
    $command = '/retro'
    if ($config.skills.retroCommand -and $config.skills.retroCommand.$provider) { $command = $config.skills.retroCommand.$provider }
    Write-Host "Starting a retrospective with $command. If the command is unknown, type /retro yourself."
    Invoke-Agent 'review' $root $command $false '' 'retro'
}

# Shows the last logged sessions: tool calls, skills used, and whether the
# skills expected for the role were used.
function Invoke-RelayLog([int]$last) {
    $sessionsFile = Join-Path $logDir 'sessions.jsonl'
    if (-not (Test-Path $sessionsFile)) {
        Write-Host "No logs yet. Add -Log to a command, or set logging.enabled in relay.config.json."
        return
    }
    $records = @(Get-Content $sessionsFile -Encoding UTF8 | Where-Object { $_ } | ForEach-Object { $_ | ConvertFrom-Json })
    $tools = @()
    $toolsFile = Join-Path $logDir 'tools.jsonl'
    if (Test-Path $toolsFile) { $tools = @(Get-Content $toolsFile -Encoding UTF8 | Where-Object { $_ } | ForEach-Object { $_ | ConvertFrom-Json }) }

    $expect = @{ research = @(); build = @('tdd'); review = @('code-review'); prbody = @('pr'); retro = @('retro') }
    if ($config.logging -and $config.logging.expect) {
        foreach ($prop in $config.logging.expect.PSObject.Properties) { $expect[$prop.Name] = @($prop.Value) }
    }

    $starts = @($records | Where-Object { $_.event -eq 'start' } | Select-Object -Last $last)
    foreach ($s in $starts) {
        $end = $records | Where-Object { $_.event -eq 'end' -and $_.session -eq $s.session } | Select-Object -First 1
        $calls = @($tools | Where-Object { $_.relaySession -eq $s.session })
        $used = @($calls | Where-Object { $_.skill } | ForEach-Object { $_.skill } | Select-Object -Unique)
        $duration = ''
        if ($end) { $duration = "$($end.seconds)s" }

        Write-Host ""
        $kind = ''
        if ($s.resume) { $kind = ' (resumed)' }
        Write-Host "$($s.session)$kind  [$($s.provider) $($s.model)] $duration"
        Write-Host "  tool calls: $($calls.Count)   skills used: $(if ($used.Count) { $used -join ', ' } else { 'none' })"
        if ($calls.Count -eq 0) { Write-Host "  WARN  no tool calls recorded: the hook may not be supported by this tool or version" }
        if ($s.resume) {
            Write-Host "  info  resumed session: skills loaded earlier in it are not counted again"
        } elseif ($s.label -and $skillsOn -and $expect.ContainsKey($s.label)) {
            foreach ($skill in $expect[$s.label]) {
                if ($used -contains $skill) { Write-Host "  ok    expected skill $skill was used" }
                elseif ($calls.Count -gt 0) { Write-Host "  MISS  expected skill $skill was not used" }
            }
        }
        $share = Join-Path $logDir "$($s.session).md"
        if (Test-Path $share) { Write-Host "  transcript: $share" }
        $claudeTranscript = $calls | Where-Object { $_.transcript } | Select-Object -First 1
        if ($claudeTranscript) { Write-Host "  transcript: $($claudeTranscript.transcript)" }
    }
}

# Checks a spec before tasks are built: the format the scripts rely on, the
# fields every task needs, and warnings for things that made runs harder
# (large tasks, open questions). Returns $false when something must be fixed.
function Invoke-RelayCheck([string]$spec, [bool]$quiet = $false) {
    $file = Get-SpecFile $spec
    $lines = @(Get-Content $file.FullName -Encoding UTF8)
    $fails = 0; $warns = 0
    $report = New-Object System.Collections.Generic.List[string]
    function Note([string]$level, [string]$text) {
        $report.Add(("  {0,-5} {1}" -f $level, $text))
        if ($level -eq 'FAIL') { Set-Variable -Scope 1 -Name fails -Value ($fails + 1) }
        if ($level -eq 'WARN') { Set-Variable -Scope 1 -Name warns -Value ($warns + 1) }
    }

    $statusLine = $lines | Where-Object { $_ -match '^\*\*Status:\*\*\s*(.+)$' } | Select-Object -First 1
    if (-not $statusLine) { Note 'FAIL' 'no "**Status:**" line' }
    elseif ($statusLine -notmatch '(approved|in progress)') { Note 'WARN' "status is not approved yet: $($statusLine -replace '^\*\*Status:\*\*\s*', '')" }

    # Split into task sections.
    $tasks = New-Object System.Collections.Generic.List[object]
    $current = $null
    foreach ($line in $lines) {
        if ($line -match '^### ') {
            if ($line -match '^### \[( |x)\] Task (\d+)\s+\S\s+\S') {
                $current = [pscustomobject]@{ number = [int]$Matches[2]; done = ($Matches[1] -eq 'x'); lines = New-Object System.Collections.Generic.List[string] }
                $tasks.Add($current)
            } elseif ($line -match '(?i)task') {
                Note 'FAIL' "task heading not in the format '### [ ] Task N - Title': $line"
                $current = $null
            } else { $current = $null }
            continue
        }
        if ($line -match '^## ') { $current = $null; continue }
        if ($current) { $current.lines.Add($line) }
    }
    if ($tasks.Count -eq 0) { Note 'FAIL' 'no tasks found' }

    $expected = 1
    foreach ($t in $tasks) {
        if ($t.number -ne $expected) { Note 'WARN' "task $($t.number) follows task $($expected - 1): numbers should count up by one" }
        $expected = $t.number + 1
        if ($t.done) { continue }
        $text = $t.lines -join "`n"
        foreach ($field in @('Files', 'Do', 'Acceptance')) {
            if ($text -notmatch "\*\*${field}:\*\*") { Note 'FAIL' "task $($t.number): no **${field}:** field" }
        }
        if ($text -notmatch '\*\*Tests at:\*\*') { Note 'WARN' "task $($t.number): no **Tests at:** field (where the tests go)" }
        $boxes = @($t.lines | Where-Object { $_ -match '^\s*- \[[ x]\]' })
        if ($boxes.Count -eq 0) { Note 'FAIL' "task $($t.number): no acceptance checkboxes" }
        $manual = @($t.lines | Where-Object { $_ -match '^\s*- \[ \]\s*\(manual\)' })
        $modelLine = @($t.lines | Where-Object { $_ -match '^\s*- \*\*Model:\*\*\s*(\S+)' }) | Select-Object -First 1
        if ($modelLine -and $modelLine -match '\*\*Model:\*\*\s*`?([^`\s]+)') { Note 'info' "task $($t.number): build model $($Matches[1])" }
        if ($manual.Count -gt 0) { Note 'info' "task $($t.number): $($manual.Count) manual check(s) for you before shipping" }
        $fileRefs = 0
        $filesLine = ($text -split "`n\s*- \*\*Do:\*\*")[0]
        $fileRefs = ([regex]::Matches($filesLine, '`[^`]+`')).Count
        $size = @($t.lines | Where-Object { $_.Trim() }).Count
        if ($fileRefs -gt 4 -or $size -gt 45) {
            Note 'WARN' "task $($t.number) is large ($fileRefs files, $size lines): small build models need more review rounds; consider splitting"
        }
    }

    # Template hints and <placeholders> that were copied instead of replaced.
    # Inline code, code blocks and HTML comments are skipped.
    $leftovers = New-Object System.Collections.Generic.List[string]
    $inFence = $false; $inComment = $false; $lineNo = 0
    foreach ($line in $lines) {
        $lineNo++
        if ($line -match '^\s*```') { $inFence = -not $inFence; continue }
        if ($inFence) { continue }
        $plain = $line -replace '`[^`]*`', ''
        if ($inComment) {
            if ($plain -match '-->') { $inComment = $false }
            continue
        }
        $plain = $plain -replace '<!--.*?-->', ''
        if ($plain -match '<!--') { $inComment = $true; $plain = $plain -replace '<!--.*$', '' }
        if ($plain -match 'relay scripts rely on it' -or $plain -match '<[A-Za-z][^<>]*\s[^<>]*>') {
            $leftovers.Add("line ${lineNo}")
        }
    }
    if ($leftovers.Count -gt 0) {
        Note 'WARN' ("template text or <placeholder> left in the spec: " + (($leftovers | Select-Object -First 3) -join ', '))
    }

    $inOpen = $false; $open = 0
    foreach ($line in $lines) {
        if ($line -match '^## ') { $inOpen = ($line -match '^## Open questions'); continue }
        if ($inOpen -and $line -match '^\s*- \S' -and $line -notmatch '<.*>') { $open++ }
    }
    if ($open -gt 0) { Note 'WARN' "$open open question(s): resolve them or mark them as decided" }

    $next = $tasks | Where-Object { -not $_.done } | Select-Object -First 1
    if (-not $quiet -or $fails -gt 0 -or $warns -gt 0) {
        Write-Host ""
        Write-Host "relay check $($file.Name): $($tasks.Count) tasks, $(@($tasks | Where-Object { $_.done }).Count) done"
        $report | ForEach-Object { Write-Host $_ }
        if ($fails -gt 0) { Write-Host "Fix the FAIL lines in the spec (or ask the research agent), commit, then run again." }
        elseif ($report.Count -eq 0) { Write-Host "  ok    spec looks good" }
    }
    return ($fails -eq 0)
}

function Invoke-RelayRun([string]$spec, [int]$task) {
    $script:inRun = $true
    if (-not (Invoke-RelayCheck $spec $true)) { throw "Spec $spec has problems (see above). Fix them before building." }
    if ($task -eq 0) { $task = Get-NextTask $spec }
    if ($task -eq 0) { Write-Host "All tasks of spec $spec are done."; return }

    while ($true) {
        Write-Host ""
        Write-Host "=== Spec $spec, task ${task}: build ==="
        Invoke-RelayBuild $spec $task $false

        Write-Host ""
        Write-Host "=== Spec $spec, task ${task}: review ==="
        Invoke-RelayReview $spec $task $false

        $shipped = $false
        $round = 1
        while (-not $shipped) {
            Show-OpenAcceptance $spec $task
            Write-Host ""
            Write-Host "Task ${task}, review round ${round}."
            if ($round -ge $maxRounds) {
                # Small build models can circle on details; past this point a
                # follow-up task is usually cheaper than another round.
                Write-Host "If only should or optional findings are left, consider shipping (s) and moving them into a follow-up task:"
                Write-Host "  .\scripts\relay.ps1 research `"Add a follow-up task to docs/specs/... with these review findings: ...`""
            }
            $choice = Read-Host "[s] ship (commit, PR, merge)  [f] send review feedback to build agent  [q] quit"
            if ($choice -eq 's') {
                Invoke-RelayShip $spec $task $true $true
                $shipped = $script:shipDone
            } elseif ($choice -eq 'f') {
                $round++
                $feedback = Save-ReviewFeedback (Get-Worktree $spec $task)
                if ($feedback) { Invoke-RelayFeedback $spec $task $feedback }
                else { Invoke-RelayBuild $spec $task $true }
                Invoke-RelayReview $spec $task $true
            } elseif ($choice -eq 'q') {
                Write-Host "Stopped. Resume with: .\scripts\relay.ps1 run $spec -Task $task"
                return
            }
        }

        if ($skillsOn) {
            $retro = Read-Host "Run a retrospective to improve the agent setup? [y/N]"
            if ($retro -eq 'y') { Invoke-RelayRetro }
        }

        $next = Get-NextTask $spec
        if ($next -eq 0) { Write-Host "All tasks of spec $spec are done."; return }
        $answer = Read-Host "Continue with task ${next}? [y/N]"
        if ($answer -ne 'y') { Write-Host "Stopped. Resume with: .\scripts\relay.ps1 run $spec"; return }
        $task = $next
    }
}

# ---------------------------------------------------------------------------
# Dispatch
# ---------------------------------------------------------------------------

$taskOrOne = $Task
if ($taskOrOne -eq 0) { $taskOrOne = 1 }

switch ($Command) {
    'research' { Invoke-RelayResearch }
    'build'    { Invoke-RelayBuild $Target $taskOrOne ([bool]$Continue) }
    'review'   { Invoke-RelayReview $Target $taskOrOne ([bool]$Continue) }
    'ship'     { Invoke-RelayShip $Target $taskOrOne ([bool]$Merge) ([bool]$Yes) }
    'run'      { Invoke-RelayRun $Target $Task }
    'status'   { Invoke-RelayStatus }
    'doctor'   { if (-not (Invoke-RelayDoctor)) { exit 1 } }
    'retro'    { Invoke-RelayRetro }
    'log'      { Invoke-RelayLog $Last }
    'check'    { if (-not (Invoke-RelayCheck $Target)) { exit 1 } }
}
