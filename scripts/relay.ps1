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
#
# Configuration lives in relay.config.json at the repository root.
# Works with Windows PowerShell 5.1 and PowerShell 7.
param(
    [Parameter(Position = 0, Mandatory = $true)]
    [ValidateSet('research', 'build', 'review', 'ship', 'run')]
    [string]$Command,

    # Spec number (e.g. 001), or the question for 'research'.
    [Parameter(Position = 1)]
    [string]$Target = '',

    [int]$Task = 0,
    [switch]$Continue,
    [switch]$Merge,
    [switch]$Yes
)
$ErrorActionPreference = 'Stop'

# ---------------------------------------------------------------------------
# Configuration
# ---------------------------------------------------------------------------

$root = (git rev-parse --show-toplevel).Trim()
if ($LASTEXITCODE -ne 0) { throw "Not inside a git repository." }

$configPath = Join-Path $root 'relay.config.json'
if (-not (Test-Path $configPath)) { throw "relay.config.json not found in $root. Run install.ps1 first." }
$config = Get-Content $configPath -Raw -Encoding UTF8 | ConvertFrom-Json

$mainBranch = 'main'
if ($config.mainBranch) { $mainBranch = $config.mainBranch }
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

# Starts the agent for a role with the provider and model from the config.
# Returns when the human ends the session (/exit).
function Invoke-Agent([string]$role, [string]$workdir, [string]$prompt, [bool]$resume) {
    $cfg = $config.roles.$role
    if (-not $cfg) { throw "Role '$role' missing in relay.config.json." }
    $model = $cfg.model

    if ($cfg.provider -eq 'copilot') {
        $perm = Get-CopilotPermissions $role
        $cliArgs = @("--agent=$role", "--allow-tool=$($perm.allow)", "--deny-tool=$($perm.deny)")
        if ($model -and $model -ne 'auto') { $cliArgs += "--model=$model" }
        if ($resume) { $cliArgs = @('--continue') + $cliArgs }
        elseif ($prompt) { $cliArgs += @('-i', $prompt) }
        $exe = 'copilot'
    } elseif ($cfg.provider -eq 'claude') {
        $cliArgs = @('--agent', $role)
        if ($model -and $model -ne 'auto') { $cliArgs += @('--model', $model) }
        if ($role -eq 'build') { $cliArgs += @('--permission-mode', 'acceptEdits') }
        if ($resume) { $cliArgs += '--continue' }
        if ($prompt) { $cliArgs += $prompt }
        $exe = 'claude'
    } else {
        throw "Unknown provider '$($cfg.provider)' for role '$role'. Use 'copilot' or 'claude'."
    }

    Write-Host ""
    Write-Host "[$role] $exe in $workdir"
    Write-Host "Type /exit when you are done."
    Write-Host ""
    Push-Location $workdir
    try { & $exe @cliArgs } finally { Pop-Location }
}

# ---------------------------------------------------------------------------
# Commands
# ---------------------------------------------------------------------------

function Invoke-RelayResearch {
    Invoke-Agent 'research' $root $Target $false
    Write-Host ""
    Write-Host "Next: read the spec in docs/specs/, set '**Status:** approved', commit and push."
    Write-Host "Then: .\scripts\relay.ps1 run <spec number>"
}

function Invoke-RelayBuild([string]$spec, [int]$task, [bool]$resume) {
    $specFile = Get-SpecFile $spec
    $worktree = Get-Worktree $spec $task
    $branch   = Get-Branch $specFile $task

    if ($resume) {
        if (-not (Test-Path $worktree)) { throw "No worktree $worktree." }
        Write-Host "Paste the review feedback into the build agent."
        Invoke-Agent 'build' $worktree '' $true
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

    Invoke-Agent 'build' $worktree "Implement task $task of docs/specs/$($specFile.Name)" $false
}

function Invoke-RelayReview([string]$spec, [int]$task, [bool]$resume) {
    $specFile = Get-SpecFile $spec
    $worktree = Get-Worktree $spec $task
    if (-not (Test-Path $worktree)) { throw "No worktree $worktree. Run build first." }
    if ($resume) {
        Invoke-Agent 'review' $worktree 'The build agent applied the feedback. Check again.' $true
    } else {
        Invoke-Agent 'review' $worktree "Review task $task of docs/specs/$($specFile.Name)" $false
    }
}

function Invoke-RelayShip([string]$spec, [int]$task, [bool]$merge, [bool]$yes) {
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

    Push-Location $worktree
    try {
        $current = (git branch --show-current).Trim()
        if ($current -ne $branch) { throw "Worktree is on '$current', expected '$branch'." }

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

        $prDone = $false
        if ($hasGh) {
            $existing = gh pr list --head $branch --state all --json number --jq 'length'
            if ($LASTEXITCODE -ne 0) {
                Write-Host "GitHub CLI could not list pull requests (not logged in to this host?)."
            } elseif ($existing -eq '0') {
                gh pr create --base $mainBranch --head $branch --title $message --body "Implements task $task of docs/specs/$($specFile.Name)."
                if ($LASTEXITCODE -ne 0) { throw "gh pr create failed." }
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

function Invoke-RelayRun([string]$spec, [int]$task) {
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
        while (-not $shipped) {
            Write-Host ""
            $choice = Read-Host "[s] ship (commit, PR, merge)  [f] feedback to build agent  [q] quit"
            if ($choice -eq 's') {
                Invoke-RelayShip $spec $task $true $true
                $shipped = $true
            } elseif ($choice -eq 'f') {
                Invoke-RelayBuild $spec $task $true
                Invoke-RelayReview $spec $task $true
            } elseif ($choice -eq 'q') {
                Write-Host "Stopped. Resume with: .\scripts\relay.ps1 run $spec -Task $task"
                return
            }
        }

        $next = Get-NextTask $spec
        if ($next -eq 0) { Write-Host "All tasks of spec $spec are done."; return }
        $answer = Read-Host "Continue with task $next? [y/N]"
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
}
