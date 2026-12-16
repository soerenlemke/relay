# End-to-end smoke test for install.ps1 and scripts/relay.ps1.
#
# Creates a throwaway repository with a local bare "origin", installs relay,
# and drives research -> build -> review -> ship with stub agents instead of
# Copilot CLI or Claude Code. No network, no AI service.
#
# Usage: pwsh -File tests/smoke.ps1     (or: powershell -File tests\smoke.ps1)
# Exit code 0 = all checks passed.
$ErrorActionPreference = 'Stop'

$relayRoot = Split-Path $PSScriptRoot -Parent
$tmp = Join-Path ([System.IO.Path]::GetTempPath()) ('relay-smoke-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Path $tmp | Out-Null
$utf8 = New-Object System.Text.UTF8Encoding $false
$script:failures = 0

function Check([bool]$condition, [string]$message) {
    if ($condition) { Write-Host "ok    $message" }
    else { Write-Host "FAIL  $message" -ForegroundColor Red; $script:failures++ }
}

# Runs a block and returns the error message, or '' if it did not throw.
function Get-ThrownMessage([scriptblock]$block) {
    try { & $block | Out-Null; return '' } catch { return $_.Exception.Message }
}

function Read-Text([string]$path) { return [System.IO.File]::ReadAllText($path, $utf8) }

# Quiet git: progress messages on stderr must not become errors in PS 5.1.
function Invoke-Git {
    $old = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try { $out = & git @args 2>&1 | ForEach-Object { "$_" } } finally { $ErrorActionPreference = $old }
    if ($LASTEXITCODE -ne 0) { throw "git $($args -join ' ') failed: $out" }
    return $out
}

# --- Stub agents on PATH ----------------------------------------------------

$bin = Join-Path $tmp 'bin'
New-Item -ItemType Directory -Path $bin | Out-Null
Copy-Item (Join-Path $PSScriptRoot 'stubs/*.ps1') $bin
# The gh stub always fails, so ship takes the "no usable GitHub CLI" path.
$env:PATH = $bin + [System.IO.Path]::PathSeparator + $env:PATH
$env:RELAY_STUB_LOG = Join-Path $tmp 'agents.log'
New-Item -ItemType File -Path $env:RELAY_STUB_LOG | Out-Null

# --- Test repository with a local origin ------------------------------------

$origin = Join-Path $tmp 'origin.git'
$repo = Join-Path $tmp 'demo'
Invoke-Git init -q --bare -b main $origin | Out-Null
Invoke-Git init -q -b main $repo | Out-Null
Push-Location $repo
try {
    Invoke-Git config user.name 'relay smoke' | Out-Null
    Invoke-Git config user.email 'smoke@example.com' | Out-Null
    Invoke-Git remote add origin $origin | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $repo 'Cargo.toml'), "[package]`nname = `"demo`"`n", $utf8)
    Invoke-Git add -A | Out-Null
    Invoke-Git commit -q -m 'init' | Out-Null
    Invoke-Git push -q -u origin main | Out-Null
} finally { Pop-Location }

# --- install.ps1 ------------------------------------------------------------

Write-Host ''
Write-Host '# install'
& (Join-Path $relayRoot 'install.ps1') -Path $repo | Out-Null

$config = Read-Text (Join-Path $repo 'relay.config.json') | ConvertFrom-Json
Check ($config.commands.test -eq 'cargo test') 'preset rust detected from Cargo.toml'
foreach ($f in @('AGENTS.md', 'scripts/relay.ps1', 'docs/specs/_TEMPLATE.md', 'docs/RELAY.md', 'docs/research/.gitkeep',
                 '.github/agents/research.agent.md', '.github/agents/build.agent.md', '.github/agents/review.agent.md',
                 '.claude/agents/research.md', '.claude/agents/build.md', '.claude/agents/review.md', '.claude/settings.json')) {
    Check (Test-Path (Join-Path $repo $f)) "installed $f"
}
$agentFile = Read-Text (Join-Path $repo '.github/agents/build.agent.md')
Check ($agentFile.StartsWith("---`nname: build`n")) 'copilot agent starts with frontmatter, no BOM'
$agents = Read-Text (Join-Path $repo 'AGENTS.md')
Check ($agents.Contains('- Test: `cargo test`')) 'AGENTS.md lists the test command'
Check ($agents.Contains('In an unattended run')) 'AGENTS.md has the rule for unattended runs'
Check ($agentFile.Contains('Unattended runs:')) 'build agent has the rule for unattended runs'
$settings = Read-Text (Join-Path $repo '.claude/settings.json') | ConvertFrom-Json
Check (@($settings.permissions.allow) -contains 'Bash(cargo:*)') 'claude settings allow cargo'
Check (@($settings.permissions.deny) -contains 'Bash(git push:*)') 'claude settings deny git push'
Check (@($settings.permissions.deny) -contains 'Bash(git reset:*)') 'claude settings deny git reset'
Check ($agentFile.Contains('`tdd`')) 'skills on: build agent mentions tdd'
$reviewAgent = Read-Text (Join-Path $repo '.claude/agents/review.md')
Check ($reviewAgent -match "tools: Read, Glob, Grep, Bash, Skill, Agent\(review-helper\)`n") 'skills on: claude review agent may use skills and the review helper'
$helper = Join-Path $repo '.claude/agents/review-helper.md'
Check ((Test-Path $helper) -and ((Read-Text $helper) -match "tools: Read, Glob, Grep, Bash`ndisallowedTools: Write, Edit")) 'skills on: read-only review helper installed'
Check ((Read-Text (Join-Path $repo '.claude/agents/research.md')) -match 'tools: .*, Skill') 'skills on: claude research agent may use the Skill tool'
Check (@($settings.permissions.allow) -contains 'Skill') 'skills on: Skill tool allowed in claude settings'
Check ($agents.Contains('## Agent skills')) 'skills on: AGENTS.md has the agent skills block'
Check (Test-Path (Join-Path $repo 'docs/agents/issue-tracker.md')) 'skills on: issue tracker doc for the skills'
Check (Test-Path (Join-Path $repo '.claude/skills/tdd/SKILL.md')) 'skills vendored: tdd copied to .claude/skills'
Check (Test-Path (Join-Path $repo '.claude/skills/LICENSE-mattpocock-skills')) 'skills vendored: license copied'
Check (Test-Path (Join-Path $repo '.claude/skills/.relay-managed.json')) 'skills vendored: managed list written'

# The hash must not depend on culture-aware sorting (Windows ignores hyphens,
# which reorders SKILL-MECHANICS.md and SKILL.md in writing-for-agents).
$oldCulture = [System.Threading.Thread]::CurrentThread.CurrentCulture
[System.Threading.Thread]::CurrentThread.CurrentCulture = 'de-DE'
try {
    $out = (& (Join-Path $repo 'scripts/relay.ps1') doctor 6>&1 | ForEach-Object { "$_" }) -join "`n"
} finally { [System.Threading.Thread]::CurrentThread.CurrentCulture = $oldCulture }
Check (-not ($out -match 'changed by hand')) 'fresh install: no skill counts as changed (any culture)'

# Skills edited or added by hand must survive a reinstall.
$tddFile = Join-Path $repo '.claude/skills/tdd/SKILL.md'
[System.IO.File]::AppendAllText($tddFile, "`nMY LOCAL EDIT`n")
$managedJson = Read-Text (Join-Path $repo '.claude/skills/.relay-managed.json') | ConvertFrom-Json
$managedJson.skills.PSObject.Properties.Remove('handoff')
[System.IO.File]::WriteAllText((Join-Path $repo '.claude/skills/.relay-managed.json'), ($managedJson | ConvertTo-Json -Depth 5), $utf8)
[System.IO.File]::WriteAllText((Join-Path $repo '.claude/skills/handoff/SKILL.md'), "---`nname: handoff`n---`nmy own handoff`n", $utf8)
$env:RELAY_USER_HOME = Join-Path $tmp 'home'
New-Item -ItemType Directory -Path (Join-Path $env:RELAY_USER_HOME '.copilot/skills/grilling') -Force | Out-Null
[System.IO.File]::WriteAllText((Join-Path $env:RELAY_USER_HOME '.copilot/skills/grilling/SKILL.md'), "personal`n", $utf8)
$out = (& (Join-Path $relayRoot 'install.ps1') -Path $repo 6>&1 | ForEach-Object { "$_" }) -join "`n"
Check ((Read-Text $tddFile).Contains('MY LOCAL EDIT')) 'reinstall keeps a skill edited by hand'
Check ($out -match 'tdd \(changed by hand') 'reinstall reports the edited skill'
Check ((Read-Text (Join-Path $repo '.claude/skills/handoff/SKILL.md')).Contains('my own handoff')) 'reinstall keeps a skill relay did not install'
Check ($out -match 'handoff \(not installed by relay\)') 'reinstall reports the foreign skill'
Check ($out -match 'grilling also in .*\.copilot') 'reinstall warns about a personal skill with the same name'
$out = (& (Join-Path $repo 'scripts/relay.ps1') doctor 6>&1 | ForEach-Object { "$_" }) -join "`n"
Check ($out -match 'WARN\s+skills changed by hand.*tdd') 'doctor lists skills changed by hand'
& (Join-Path $relayRoot 'install.ps1') -Path $repo -ForceSkills | Out-Null
Check (-not (Read-Text $tddFile).Contains('MY LOCAL EDIT')) '-ForceSkills restores the vendored skill'
Check (-not (Read-Text (Join-Path $repo '.claude/skills/handoff/SKILL.md')).Contains('my own handoff')) '-ForceSkills replaces the foreign skill'
Remove-Item -Recurse -Force $env:RELAY_USER_HOME

# Second run: config kept, relay block replaced instead of duplicated, own text kept.
[System.IO.File]::WriteAllText((Join-Path $repo 'AGENTS.md'), "# Mine`n`nKeep me.`n`n" + $agents, $utf8)
$config.roles.review.provider = 'claude'
$config.roles.review.model = 'sonnet'
$config | Add-Member -NotePropertyName attribution -NotePropertyValue $false -Force
[System.IO.File]::WriteAllText((Join-Path $repo 'relay.config.json'), ($config | ConvertTo-Json -Depth 10), $utf8)
& (Join-Path $relayRoot 'install.ps1') -Path $repo | Out-Null
$agents = Read-Text (Join-Path $repo 'AGENTS.md')
Check (([regex]::Matches($agents, 'relay:begin')).Count -eq 1) 'reinstall keeps exactly one relay block'
Check ($agents.Contains('Keep me.')) 'reinstall keeps own AGENTS.md content'
Check ((Read-Text (Join-Path $repo '.claude/agents/review.md')).Contains("model: sonnet`n")) 'claude review agent gets model from config'
$settings = Read-Text (Join-Path $repo '.claude/settings.json') | ConvertFrom-Json
Check ($settings.attribution.commit -eq '' -and $settings.attribution.pr -eq '') 'attribution false: claude settings turn off attribution'
Check (-not (Read-Text (Join-Path $repo 'scripts/relay.ps1')).Contains("`$relayVersion = 'dev'")) 'installed relay.ps1 records the relay version'

Push-Location $repo
try {
    Invoke-Git add -A | Out-Null
    Invoke-Git commit -q -m 'install relay' | Out-Null
    Invoke-Git push -q | Out-Null

    $relay = Join-Path $repo 'scripts/relay.ps1'

    # --- research -------------------------------------------------------------
    Write-Host ''
    Write-Host '# research'
    & $relay research 'Build a demo' | Out-Null
    Check (Test-Path (Join-Path $repo 'docs/specs/001-demo.md')) 'research agent wrote the spec'
    $log = Get-Content $env:RELAY_STUB_LOG
    Check (($log | Where-Object { $_ -like 'copilot|research|False|Build a demo|*' }).Count -eq 1) 'research ran via copilot with the prompt'

    # Build must refuse an uncommitted spec.
    $msg = Get-ThrownMessage { & $relay build 001 -Task 1 }
    Check ($msg -like '*uncommitted*') "build refuses uncommitted spec ($msg)"
    Invoke-Git add -A | Out-Null
    Invoke-Git commit -q -m 'spec: 001' | Out-Null
    Invoke-Git push -q | Out-Null

    # --- build ----------------------------------------------------------------
    Write-Host ''
    Write-Host '# build'
    & $relay build 001 -Task 1 | Out-Null
    $worktree = Join-Path $tmp 'demo-001-t1'
    Check (Test-Path $worktree) 'worktree demo-001-t1 created next to the repo'
    Push-Location $worktree
    try { $branch = (Invoke-Git branch --show-current) } finally { Pop-Location }
    Check ($branch -eq 'feature/001-demo-task1') "worktree is on feature/001-demo-task1 ($branch)"
    Check (Test-Path (Join-Path $worktree 'task1.txt')) 'build agent changed files in the worktree'
    Check (-not (Test-Path (Join-Path $repo 'task1.txt'))) 'main folder untouched'
    $line = (Get-Content $env:RELAY_STUB_LOG | Where-Object { $_ -like 'copilot|build|*' } | Select-Object -Last 1)
    Check ($line -like '*shell(cargo:*)*') 'build agent may run cargo'
    Check ($line -like '*--deny-tool=*shell(git commit)*') 'build agent may not commit'
    Check ($line -like '*--excluded-tools=run_dynamic_workflow*') 'copilot does not see run_dynamic_workflow'
    Check ($line -like '*Implement task 1 of docs/specs/001-demo.md*') 'build prompt passed with -i'
    Check (-not ($line -like '*fast-model*')) 'build of task 1 keeps the configured model'

    & $relay build 001 -Task 1 -Continue | Out-Null
    $line = (Get-Content $env:RELAY_STUB_LOG | Select-Object -Last 1)
    Check ($line -like 'copilot|build|True|*') 'build -Continue resumes the session'

    # --- review ---------------------------------------------------------------
    Write-Host ''
    Write-Host '# review'
    & $relay review 001 -Task 1 | Out-Null
    $line = (Get-Content $env:RELAY_STUB_LOG | Select-Object -Last 1)
    Check ($line -like 'claude|review|False|Review task 1 of docs/specs/001-demo.md.|*') 'review runs via claude as configured'
    Check ($line -like '*--model sonnet*') 'review uses the configured model'
    Check ($line -like "*|$worktree|*") 'review runs inside the worktree'

    # --- logging --------------------------------------------------------------
    Write-Host ''
    Write-Host '# logging'
    $out = (& $relay log 6>&1 | ForEach-Object { "$_" }) -join "`n"
    Check ($out -match 'No logs yet') 'log without logs explains how to turn logging on'
    & $relay review 001 -Task 1 -Log | Out-Null
    Check (-not (Test-Path (Join-Path $worktree '.claude/settings.local.json'))) 'logging: hook settings removed after the session'
    $toolsLog = Join-Path $repo '.relay/logs/tools.jsonl'
    Check (Test-Path $toolsLog) 'logging: tool calls logged in the main repo'
    $out = (& $relay log 6>&1 | ForEach-Object { "$_" }) -join "`n"
    Check ($out -match 'review-001-t1') 'log lists the review session'
    Check ($out -match 'skills used: code-review') 'log: claude skill tool call counted'
    Check ($out -match 'ok\s+expected skill code-review') 'log: expected review skill found'
    Check ($out -match 'transcript: /tmp/cs1.jsonl') 'log: claude transcript path shown'

    # Copilot: skill read from SKILL.md, transcript via --share, existing local settings kept.
    $localSettings = Join-Path $worktree '.claude/settings.local.json'
    [System.IO.File]::WriteAllText($localSettings, '{"permissions":{"allow":["Bash(ls:*)"]}}', $utf8)
    $before = Read-Text $localSettings
    & $relay build 001 -Task 1 -Continue -Log | Out-Null
    Check ((Read-Text $localSettings) -eq $before) 'logging: own settings.local.json restored unchanged'
    Remove-Item $localSettings
    $line = (Get-Content $env:RELAY_STUB_LOG | Select-Object -Last 1)
    Check ($line -like '*--share*build-001-t1.md*') 'logging: copilot writes its transcript with --share'
    $out = (& $relay log 6>&1 | ForEach-Object { "$_" }) -join "`n"
    Check (-not ($out -match 'MISS\s+expected skill tdd')) 'log: resumed session not counted as missing a skill'
    Check ($out -match 'build-001-t1 \(resumed\)') 'log: resumed session marked'
    $tools = @(Get-Content $toolsLog | ForEach-Object { $_ | ConvertFrom-Json })
    Check (@($tools | Where-Object { $_.toolSession -eq 'cp1' }).Count -ge 1) 'logging: copilot camelCase payload parsed'
    Check ((Read-Text (Join-Path $repo '.gitignore')) -match '/\.relay/') 'install: logs ignored by git'

    # --- run: feedback round ---------------------------------------------------
    Write-Host ''
    Write-Host '# run, feedback'
    $psExe = (Get-Process -Id $PID).Path
    $out = ("f`nq`n" | & $psExe -NoProfile -File $relay run 001 -Task 1 2>&1 | ForEach-Object { "$_" }) -join "`n"
    $log = @(Get-Content $env:RELAY_STUB_LOG)
    Check (@($log | Where-Object { $_ -like "claude||True|Copy the 'Feedback for the build agent'*--continue*" }).Count -eq 1) 'f: review session asked to save its feedback'
    Check (@($log | Where-Object { $_ -like 'copilot|build|False|Apply the review feedback in .relay/feedback.md to task 1*' }).Count -eq 1) 'f: build agent started with the feedback'
    Check (-not (Test-Path (Join-Path $worktree '.relay/feedback.md'))) 'f: feedback file removed after the build session'
    Check (@($log | Where-Object { $_ -like '*Review task 1 of docs/specs/001-demo.md.*type /exit, then choose s*' }).Count -ge 1) 'run: review told to show the next step'
    Check ($out -match 'Stopped\. Resume with') 'run: q stops the loop'
    Check ($out -match 'review round 1' -and $out -match 'review round 2') 'run: review rounds are counted'
    Check (-not ($out -match 'follow-up task')) 'run: no follow-up hint before round 3'
    Check ($out -match 'Open acceptance items for task 1' -and $out -match '- works') 'run: open acceptance items shown before the choice'
    Check (-not ($out -match 'not changed')) 'run: no untouched-files note when the listed file changed'

    $env:RELAY_STUB_NO_FEEDBACK = '1'
    $out = ("f`nf`nq`n" | & $psExe -NoProfile -File $relay run 001 -Task 1 2>&1 | ForEach-Object { "$_" }) -join "`n"
    Remove-Item env:RELAY_STUB_NO_FEEDBACK
    Check ($out -match 'Paste the .Feedback for the build agent') 'f without saved feedback: asks to paste it'
    Check ($out -match 'review round 3' -and $out -match 'follow-up task') 'run: from round 3 suggests shipping and a follow-up task'

        # --- ship -----------------------------------------------------------------
    Write-Host ''
    Write-Host '# ship'
    $out = ("n`n" | & $psExe -NoProfile -File $relay ship 001 -Task 1 2>&1 | ForEach-Object { "$_" }) -join "`n"
    Check ($out -match 'open acceptance items' -and $out -match 'works') 'ship lists open acceptance items'
    Check ($out -match 'Not shipped') 'ship stops when open items are not confirmed'
    Check (-not (Invoke-Git ls-remote origin 'refs/heads/feature/001-demo-task1')) 'nothing pushed without confirmation'
    $out = & $relay ship 001 -Task 1 -Yes 6>&1 | ForEach-Object { "$_" }
    $remote = Invoke-Git ls-remote origin 'refs/heads/feature/001-demo-task1'
    Check ([bool]$remote) 'ship pushed the task branch'
    $subject = Invoke-Git log -1 --format=%s 'feature/001-demo-task1'
    Check ($subject -eq 'feat: First step (spec 001, task 1)') "commit message from task heading ($subject)"
    Check (($out -join "`n") -like '*compare/main...feature/001-demo-task1*') 'gh not usable: prints pull request link'

    # Merge by hand (no gh in the test), then task 1 must count as done.
    Invoke-Git merge -q --no-edit 'feature/001-demo-task1' | Out-Null
    Invoke-Git push -q | Out-Null
    $msg = Get-ThrownMessage { & $relay build 001 -Task 1 }
    Check ($msg -like '*already done*') "finished task is not built again ($msg)"

    # Spec edited in the main folder instead of the worktree.
    $mainSpec = Join-Path $repo 'docs/specs/001-demo.md'
    $specBefore = Read-Text $mainSpec
    [System.IO.File]::WriteAllText($mainSpec, $specBefore + "`n<!-- ticked in the wrong folder -->`n", $utf8)
    $msg = Get-ThrownMessage { & $relay build 001 -Task 2 }
    Check ($msg -like '*uncommitted spec changes*git stash*') 'main folder spec edits get a clear message'
    [System.IO.File]::WriteAllText($mainSpec, $specBefore, $utf8)

    # --- check ------------------------------------------------------------------
    Write-Host ''
    Write-Host '# check'
    $out = (& $relay check 001 6>&1 | ForEach-Object { "$_" }) -join "`n"
    Check ($out -match 'info\s+task 2: 1 manual check') 'check: counts manual checks'
    Check ($out -match 'info\s+task 2: build model fast-model') 'check: shows the model of a task'
    Check (-not ($out -match 'FAIL')) 'check: the demo spec passes'
    Check (-not ($out -match 'template text')) 'check: no template leftovers in the demo spec'
    $badSpec = Join-Path $repo 'docs/specs/002-bad.md'
    [System.IO.File]::WriteAllText($badSpec, "# 002 - Bad`n`n**Status:** draft`n`n## Tasks`n`n### Task 1: no checkbox`n`n### [ ] Task 2 - No fields`n`ntext`n", $utf8)
    $out = (& $psExe -NoProfile -File $relay check 002 2>&1 | ForEach-Object { "$_" }) -join "`n"
    $code = $LASTEXITCODE
    Check ($code -ne 0) 'check: exit code 1 for a broken spec'
    Check ($out -match "FAIL\s+task heading not in the format") 'check: wrong task heading reported'
    Check ($out -match 'FAIL\s+task 2: no \*\*Files:\*\* field') 'check: missing fields reported'
    Check ($out -match 'WARN\s+status is not approved') 'check: draft status reported'
    $leftSpec = Join-Path $repo 'docs/specs/003-left.md'
    $leftText = "# 003 - Left`n`n**Status:** approved`n`n## Tasks`n`nKeep the heading format: the relay scripts rely on it.`n`n" +
        "### [ ] Task 1 - One`n`n- **Files:** ``a.txt`` (create)`n- **Do:** <precise description of the change>`n- **Tests at:** the file`n" +
        "- **Acceptance:**`n  - [ ] ``Record<string, number>`` in code is fine`n  - [ ] works`n`n<!-- a comment with <some placeholder> is fine -->`n"
    [System.IO.File]::WriteAllText($leftSpec, $leftText, $utf8)
    $out = (& $relay check 003 6>&1 | ForEach-Object { "$_" }) -join "`n"
    Check ($out -match 'WARN\s+template text or <placeholder> left in the spec: line 7, line 12') "check: template leftovers reported ($out)"
    Remove-Item $leftSpec

    # Open questions: decided lines, recommendations, required sections.
    $qSpec = Join-Path $repo 'docs/specs/010-questions.md'
    $qHead = "# 010 - Questions`n`n**Status:** STATUS`n`n## Tasks`n`n### [ ] Task 1 - One`n`n- **Files:** ``a.txt`` (create)`n- **Do:** it`n- **Tests at:** the file`n- **Acceptance:**`n  - [ ] works`n`n## Open questions`n`n"
    [System.IO.File]::WriteAllText($qSpec, ($qHead -creplace 'STATUS', 'draft') + "- **Decided (2026-12-09):** use the cache.`n- **Which port?** Unclear.`n  More text.`n", $utf8)
    $out = (& $relay check 010 6>&1 | ForEach-Object { "$_" }) -join "`n"
    Check ($out -match 'WARN\s+1 open question\(s\) without a decision: line 18') "check: one undecided question ($out)"
    [System.IO.File]::WriteAllText($qSpec, ($qHead -creplace 'STATUS', 'approved') + "- **Decided (2026-12-09):** use the cache.`n- **Which port?** Recommendation: 8080.`n", $utf8)
    $out = (& $relay check 010 6>&1 | ForEach-Object { "$_" }) -join "`n"
    Check ($out -notmatch 'WARN\s+\d+ open question' -and $out -match 'info\s+1 open question\(s\) decided by their recommendation') "check: approved spec, question with a recommendation ($out)"
    [System.IO.File]::WriteAllText($qSpec, ($qHead -creplace 'STATUS', 'approved') + "- **Decided:** all questions with their recommendation.`n- **Which port?** Unclear.`n", $utf8)
    $out = (& $relay check 010 6>&1 | ForEach-Object { "$_" }) -join "`n"
    Check ($out -notmatch 'open question') "check: 'all with their recommendation' settles every question ($out)"
    $configPath = Join-Path $repo 'relay.config.json'
    $savedConfig = Read-Text $configPath
    $config = $savedConfig | ConvertFrom-Json
    $config | Add-Member -NotePropertyName spec -NotePropertyValue ([pscustomobject]@{ requiredSections = @('Privacy'); decidedMarkers = @('Decided', 'Entschieden'); recommendationMarkers = @('Recommendation', 'Empfehlung') }) -Force
    [System.IO.File]::WriteAllText($configPath, ($config | ConvertTo-Json -Depth 10), $utf8)
    [System.IO.File]::WriteAllText($qSpec, ($qHead -creplace 'STATUS', 'draft') + "- **Entschieden (9.12.):** Port 8080.`n", $utf8)
    $out = (& $relay check 010 6>&1 | ForEach-Object { "$_" }) -join "`n"
    Check ($out -match 'FAIL\s+missing section ## Privacy') "check: required section missing ($out)"
    Check ($out -notmatch 'open question') "check: German decided marker from the config ($out)"
    [System.IO.File]::WriteAllText($qSpec, ($qHead -creplace 'STATUS', 'approved'), $utf8)
    $msg = Get-ThrownMessage { & $relay autopilot 010 -DryRun }
    Check ($msg -like '*has problems*') "autopilot refuses a spec without a required section ($msg)"
    [System.IO.File]::WriteAllText($configPath, $savedConfig, $utf8)
    Remove-Item $qSpec
    # The template's example question is a placeholder, not an open question.
    $tplCopy = Join-Path $repo 'docs/specs/011-template.md'
    Copy-Item (Join-Path $repo 'docs/specs/_TEMPLATE.md') $tplCopy
    $out = (& $relay check 011 6>&1 | ForEach-Object { "$_" }) -join "`n"
    Check ($out -notmatch 'open question' -and $out -match 'template text or <placeholder>') "check: template question counts as a placeholder ($out)"
    Remove-Item $tplCopy
    $msg = Get-ThrownMessage { & $relay run 002 }
    Check ($msg -like '*has problems*') 'run refuses a broken spec'
    Remove-Item $badSpec

    # --- autopilot: guards and dry run -------------------------------------------
    $before = @(Get-Content $env:RELAY_STUB_LOG).Count
    $out = (& $relay autopilot 001 -DryRun 6>&1 | ForEach-Object { "$_" }) -join "`n"
    Check ($out -match '001 task 2: Second step') "autopilot -DryRun lists the open task ($out)"
    Check ($out -match 'feedback\.jsonl') 'autopilot -DryRun says that feedback is kept'
    Check ($out -match 'Lessons at the end of the run: onFeedback') 'autopilot -DryRun names the lessons mode'
    Check (@(Get-Content $env:RELAY_STUB_LOG).Count -eq $before) 'autopilot -DryRun starts no agent'
    $msg = Get-ThrownMessage { & $relay autopilot 001 -Branch main }
    Check ($msg -like '*never on main*') "autopilot refuses main ($msg)"
    $draftSpec = Join-Path $repo 'docs/specs/006-draft.md'
    [System.IO.File]::WriteAllText($draftSpec, "# 006 - Draft`n`n**Status:** draft`n`n## Tasks`n`n### [ ] Task 1 - One`n`n- **Files:** ``a.txt`` (create)`n- **Do:** it`n- **Tests at:** the file`n- **Acceptance:**`n  - [ ] works`n", $utf8)
    $msg = Get-ThrownMessage { & $relay autopilot 006 }
    Check ($msg -like '*not approved*') "autopilot refuses a draft spec ($msg)"
    Remove-Item $draftSpec

    # --- status and doctor ----------------------------------------------------
    Write-Host ''
    Write-Host '# status, doctor'
    $out = (& $relay status 6>&1 | ForEach-Object { "$_" }) -join "`n"
    Check ($out -match '001-demo\s+approved\s+1/2 done, next: task 2') "status shows progress of spec 001"
    $env:RELAY_STUB_SKILLS = '1'
    $out = (& $relay doctor 6>&1 | ForEach-Object { "$_" }) -join "`n"
    Check ($out -match 'ok\s+copilot') 'doctor finds copilot'
    Check ($out -match 'ok\s+relay [0-9a-f]{7}') 'doctor shows the installed relay version'
    Check ($out -match 'WARN\s+GitHub CLI not logged in') 'doctor warns about gh without login'
    Check ($out -match 'WARN\s+autopilot:') 'doctor has an autopilot line'
    Check ($out -match 'ok\s+skills vendored') 'doctor finds the vendored skills'
    Check ($out -match 'WARN\s+skills plugin also installed for claude') 'doctor warns when skills would load twice'
    Check ($out -match 'Ready\.') 'doctor: nothing required missing'
    Check (-not ($out -match 'cannot load skills')) 'doctor: claude agents may load skills'
    $reviewAgentPath = Join-Path $repo '.claude/agents/review.md'
    $reviewAgentText = Read-Text $reviewAgentPath
    [System.IO.File]::WriteAllText($reviewAgentPath, $reviewAgentText.Replace(', Skill', ''), $utf8)
    $out = (& $relay doctor 6>&1 | ForEach-Object { "$_" }) -join "`n"
    Check ($out -match 'WARN\s+claude agents cannot load skills.*review') 'doctor warns when a claude agent has no Skill tool'
    [System.IO.File]::WriteAllText($reviewAgentPath, $reviewAgentText, $utf8)

    # --- task 2: logged-in gh, PR body from the pr skill, merge and clean up --
    Write-Host ''
    Write-Host '# ship with gh and -Merge'
    $env:RELAY_STUB_GH = 'ok'
    & $relay build 001 -Task 2 | Out-Null
    $line = (Get-Content $env:RELAY_STUB_LOG | Where-Object { $_ -like 'copilot|build|*' } | Select-Object -Last 1)
    Check ($line -like '*--model=fast-model*') 'build uses the model named in the task'
    $out = ("n`n" | & $psExe -NoProfile -File $relay ship 001 -Task 2 2>&1 | ForEach-Object { "$_" }) -join "`n"
    Check ($out -match 'lists files that were not changed' -and $out -match 'task2-extra\.txt') 'ship warns about listed files that were not changed'
    Check ($out -match 'Not shipped') 'ship stops when untouched files are not confirmed'
    & $relay ship 001 -Task 2 -Merge -Yes | Out-Null
    $log = Get-Content $env:RELAY_STUB_LOG
    Check (@($log | Where-Object { $_ -like 'claude||False|Write the pull request body*' }).Count -eq 1) 'PR body written by a one-shot agent'
    Check (@($log | Where-Object { $_ -like 'gh|pr create|*--body-file*|body=## Summary  stub body*' }).Count -eq 1) 'PR created with the generated body'
    Check (@($log | Where-Object { $_ -like 'gh|pr create|*Generated with*' }).Count -eq 0) 'attribution false: tool footer removed from the PR body'
    Check (@($log | Where-Object { $_ -eq 'gh|pr merge|feature/001-demo-task2' }).Count -eq 1) 'PR merged'
    Check (-not (Test-Path (Join-Path $tmp 'demo-001-t2'))) 'worktree removed after merge'
    Check (Test-Path (Join-Path $repo 'task2.txt')) 'main has the merged task'
    $local = Invoke-Git branch --list 'feature/001-demo-task2'
    Check (-not $local) 'local task branch deleted'
    $out = (& $relay status 6>&1 | ForEach-Object { "$_" }) -join "`n"
    Check ($out -match '2/2 done, all done') 'status: spec 001 complete'
    $env:RELAY_STUB_GH = ''

    # --- autopilot ------------------------------------------------------------------
    Write-Host ''
    Write-Host '# autopilot'
    $config = Read-Text (Join-Path $repo 'relay.config.json') | ConvertFrom-Json
    $config.commands = [pscustomobject]@{ format = 'checkcmd format'; formatCheck = ''; lint = ''; test = 'checkcmd test' }
    [System.IO.File]::WriteAllText((Join-Path $repo 'relay.config.json'), ($config | ConvertTo-Json -Depth 10), $utf8)
    $autoSpec = "# 004 - Auto`n`n**Status:** approved`n`n## Tasks`n`n" +
        "### [ ] Task 1 - First auto step`n`n- **Files:** ``task1.txt`` (modify)`n- **Do:** write it`n- **Tests at:** the file`n- **Acceptance:**`n  - [ ] works`n  - [ ] (manual) look at it`n`n" +
        "### [ ] Task 2 - Second auto step`n`n- **Files:** ``auto2.txt`` (create)`n- **Do:** write it`n- **Tests at:** the file`n- **Acceptance:**`n  - [ ] works`n`n## Implementation notes`n"
    [System.IO.File]::WriteAllText((Join-Path $repo 'docs/specs/004-auto.md'), $autoSpec, $utf8)
    $nextSpec = "# 005 - Next`n`n**Status:** approved`n`n## Tasks`n`n### [ ] Task 1 - Next step`n`n- **Files:** ``task1.txt`` (modify)`n- **Do:** write it`n- **Tests at:** the file`n- **Acceptance:**`n  - [ ] works`n`n## Implementation notes`n"
    [System.IO.File]::WriteAllText((Join-Path $repo 'docs/specs/005-next.md'), $nextSpec, $utf8)
    Invoke-Git add -A | Out-Null
    Invoke-Git commit -q -m 'autopilot specs' | Out-Null
    Invoke-Git push -q | Out-Null
    $mainBefore = (Invoke-Git rev-parse origin/main | Select-Object -First 1).Trim()
    # The bare origin keeps a reflog, so each push to a branch can be counted.
    Invoke-Git -C $origin config core.logAllRefUpdates true | Out-Null

    # Lock: a second run on the same branch stops; dry runs only report it.
    $lockFile = Join-Path $repo '.relay/autopilot-autopilot.lock'
    New-Item -ItemType Directory -Path (Split-Path $lockFile -Parent) -Force | Out-Null
    $out = (& $relay autopilot '004' -DryRun 6>&1 | ForEach-Object { "$_" }) -join "`n"
    Check ($out -match 'No other run holds the lock' -and -not (Test-Path $lockFile)) "autopilot -DryRun takes no lock ($out)"
    Check ($out -match 'Push: spec') 'autopilot -DryRun names the push mode'
    $ownLock = '{"pid":' + $PID + ',"branch":"autopilot","started":"2026-12-09T06:00:00+01:00","host":"' + [Environment]::MachineName + '"}'
    [System.IO.File]::WriteAllText($lockFile, $ownLock, $utf8)
    $before = @(Get-Content $env:RELAY_STUB_LOG).Count
    $out = (& $relay autopilot '004' -DryRun 6>&1 | ForEach-Object { "$_" }) -join "`n"
    Check ($out -match "holds the lock on autopilot.*pid $PID") "autopilot -DryRun reports a held lock ($out)"
    $msg = Get-ThrownMessage { & $relay autopilot '004' }
    Check ($msg -like '*Another autopilot run is active on autopilot*') "autopilot stops while another run holds the lock ($msg)"
    Check (@(Get-Content $env:RELAY_STUB_LOG).Count -eq $before) 'autopilot: no agent while the lock is held'
    Check ((Read-Text $lockFile) -eq $ownLock) 'autopilot: a held lock is left alone'
    # A lock whose process is gone is replaced; the run goes on.
    [System.IO.File]::WriteAllText($lockFile, ($ownLock -replace '"pid":\d+', '"pid":2147483000'), $utf8)

    $before = @(Get-Content $env:RELAY_STUB_LOG).Count
    $env:RELAY_STUB_GH = 'ok'
    $out = (& $relay autopilot '004,005' 6>&1 3>&1 | ForEach-Object { "$_" }) -join "`n"
    $env:RELAY_STUB_GH = ''
    Check ($out -match 'stale autopilot lock') "autopilot replaces a stale lock ($out)"
    Check (-not (Test-Path $lockFile)) 'autopilot: lock removed after the run'
    $pushes = @(Invoke-Git -C $origin reflog show --format=%H refs/heads/autopilot).Count
    Check ($pushes -eq 2) "autopilot push spec: one push per spec ($pushes)"
    Invoke-Git fetch -q origin | Out-Null
    $mainAfter = (Invoke-Git rev-parse origin/main | Select-Object -First 1).Trim()
    Check ($mainAfter -eq $mainBefore) 'autopilot: main on the remote unchanged'
    $subjects = (Invoke-Git log --format=%s origin/autopilot) -join "`n"
    Check ($subjects -match 'Second auto step \(spec 004, task 2\)') "autopilot: task 2 of 004 on the branch ($out)"
    Check ($subjects -match 'Next step \(spec 005, task 1\)') 'autopilot: spec 005 built as well'
    $agentLines = @(Get-Content $env:RELAY_STUB_LOG | Select-Object -Skip $before)
    $builds = @($agentLines | Where-Object { $_ -like 'copilot|build|*' })
    Check ($builds.Count -eq 3) "autopilot: one build per task ($($builds.Count))"
    Check ($builds.Count -gt 0 -and $builds[0] -like '*--agent=build -p *' -and $builds[0] -like '*--no-ask-user*') 'autopilot: non-interactive copilot build with the build agent'
    Check ($builds.Count -gt 0 -and $builds[0] -like '*unattended run*') 'autopilot: build prompt says the run is unattended'
    Check ($builds.Count -eq 3 -and $builds[0] -like '*004-auto.md*' -and $builds[2] -like '*005-next.md*') 'autopilot: specs in the given order'
    $reviews = @($agentLines | Where-Object { $_ -like 'claude|review|*' })
    Check ($reviews.Count -eq 3 -and $reviews[0] -like '*--agent review -p *') 'autopilot: non-interactive claude review'
    Check ($reviews.Count -gt 0 -and $reviews[0] -notlike '*acceptEdits*') 'autopilot: review without edit rights'
    $apLog = (Invoke-Git show origin/autopilot:docs/autopilot/LOG.md) -join "`n"
    Check ($apLog -match '004-t2 - checks ok') "autopilot: LOG.md lists the task ($apLog)"
    $apQuestions = (Invoke-Git show origin/autopilot:docs/autopilot/QUESTIONS.md) -join "`n"
    Check ($apQuestions -match '004-t1: open acceptance item: \(manual\) look at it') 'autopilot: QUESTIONS.md lists the manual check'
    Check ($apQuestions -match '004-t2: listed file not changed: auto2\.txt') 'autopilot: QUESTIONS.md lists an untouched file'
    Check (@($agentLines | Where-Object { $_ -like 'gh|pr create|*--draft*--head autopilot*' }).Count -ge 1) 'autopilot: draft pull request created'
    Check (-not (Test-Path (Join-Path $tmp 'demo-004-t1'))) 'autopilot: task worktree removed after shipping'
    $prBody = Read-Text ($env:RELAY_STUB_LOG + '.body')
    Check ($prBody -match '<!-- relay:spec 004 -->' -and $prBody -match '## 004 - Auto' -and $prBody -match '- 2\. Second auto step') "autopilot: PR section for spec 004 with its tasks ($prBody)"
    Check ($prBody -match '(?s)Try it:\s+- look at it' -and $prBody -match '(?s)Left for you:.*- 004-t2: listed file not changed') 'autopilot: PR section lists manual checks and questions'
    Check ($prBody -match '<!-- relay:spec 005 -->' -and $prBody -match '## 005 - Next') 'autopilot: PR section for spec 005'
    $prFile = (Invoke-Git show origin/autopilot:docs/autopilot/PULL_REQUEST.md) -join "`n"
    Check ($prFile -match '## 004 - Auto' -and $prFile -match '## 005 - Next') 'autopilot: PULL_REQUEST.md on the branch has the spec sections'
    $runLines = @(Invoke-Git show origin/autopilot:docs/autopilot/runs.jsonl | Where-Object { $_ })
    $runRecs = @($runLines | ForEach-Object { $_ | ConvertFrom-Json })
    Check ($runRecs.Count -eq 3) "run record: one line per task ($($runRecs.Count))"
    $first = $runRecs[0]
    $fields = @('run', 'spec', 'task', 'start', 'end', 'minutes', 'builds', 'rounds', 'models', 'gates', 'result', 'costUsd', 'inputTokens', 'outputTokens')
    Check (@($fields | Where-Object { $first.PSObject.Properties.Name -notcontains $_ }).Count -eq 0) "run record: all fields ($($runLines[0]))"
    Check ($first.spec -eq '004' -and [int]$first.task -eq 1 -and [int]$first.builds -eq 1 -and $first.result -eq 'shipped' -and $first.models.review -eq 'claude/sonnet') 'run record: spec, task, builds, result and models'
    Check ([double]$first.costUsd -eq 0.01 -and [long]$first.inputTokens -eq 105 -and [long]$first.outputTokens -eq 20) 'run record: cost and tokens from the Claude JSON output'
    Check (@($runRecs | ForEach-Object { $_.run } | Select-Object -Unique).Count -eq 1) 'run record: the tasks of one run share its id'

    # relay state -Json: one JSON object on stdout, nothing else.
    $oldEap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try { $stateText = (& $psExe -NoProfile -File $relay state -Json 2>$null) -join "`n"; $stateCode = $LASTEXITCODE } finally { $ErrorActionPreference = $oldEap }
    $state = $null
    try { $state = $stateText | ConvertFrom-Json } catch { }
    Check ($stateCode -eq 0 -and $null -ne $state) "state -Json: stdout parses as JSON ($($stateText.Length) chars)"
    $fieldsState = @('generated', 'repo', 'branch', 'mainBranch', 'notes', 'locks', 'stop', 'queue', 'specs', 'gates', 'questions', 'log', 'runs', 'commits', 'ci', 'pr')
    Check ($state -and @($fieldsState | Where-Object { $state.PSObject.Properties.Name -notcontains $_ }).Count -eq 0) 'state -Json: all top-level fields'
    $s004 = @($state.specs) | Where-Object { $_.number -eq '004' }
    Check ($s004 -and @($s004.tasks | Where-Object { $_.done }).Count -eq 2 -and $s004.title -eq '004 - Auto') 'state: spec 004 with two done tasks'
    Check ($s004 -and @($s004.tasks[0].acceptance | Where-Object { $_.manual -and $_.text -eq 'look at it' }).Count -eq 1) 'state: an acceptance item with manual true'
    Check (@($state.log | Where-Object { $_ -match '004-t2 - checks ok' }).Count -ge 1) 'state: a log line'
    Check (@($state.commits | Where-Object { $_.spec -eq '004' -and $_.task -eq 2 }).Count -eq 1) 'state: a commit with spec 004 and task 2'
    Check (@($state.questions | Where-Object { $_.spec -eq '004' -and $_.task -eq 1 -and $_.text -match 'open acceptance item' }).Count -ge 1) 'state: QUESTIONS.md lines with spec and task'
    Check (@($state.runs).Count -eq 3 -and $state.branch -eq 'autopilot') 'state: runs from runs.jsonl'
    $wrapSpec = Join-Path $repo 'docs/specs/028-wrap.md'
    [System.IO.File]::WriteAllText($wrapSpec, "# 028 - Wrap`n`n**Status:** draft`n`n## Tasks`n`n### [ ] Task 1 - Wrapped`n`n- **Files:** ``a.txt`` (create)`n- **Do:** it`n- **Acceptance:**`n  - [ ] (manual) a long item that`n        goes on here`n  - [ ] short`n", $utf8)
    $wState = (& $relay state -Json) -join "`n" | ConvertFrom-Json
    Remove-Item $wrapSpec
    $wItems = @((@($wState.specs) | Where-Object { $_.number -eq '028' }).tasks[0].acceptance)
    Check ($wItems.Count -eq 2 -and $wItems[0].text -eq 'a long item that goes on here' -and $wItems[0].manual -and $wItems[1].text -eq 'short') "state: a wrapped acceptance item is joined ($($wItems | ForEach-Object { $_.text }))"

    $before = @(Get-Content $env:RELAY_STUB_LOG).Count
    $humanBody = Join-Path $tmp 'pr-body.md'
    [System.IO.File]::WriteAllText($humanBody, "Notes from the human.`n`n" + $prBody + "`nMore from the human.`n", $utf8)
    $env:RELAY_STUB_GH = 'ok'; $env:RELAY_STUB_PR_COUNT = '1'; $env:RELAY_STUB_PR_BODY = $humanBody
    $out = (& $relay autopilot '004,005' 6>&1 | ForEach-Object { "$_" }) -join "`n"
    $env:RELAY_STUB_GH = ''; $env:RELAY_STUB_PR_COUNT = ''; $env:RELAY_STUB_PR_BODY = ''
    $prBody2 = Read-Text ($env:RELAY_STUB_LOG + '.body')
    Check ($prBody2 -match 'Notes from the human' -and $prBody2 -match 'More from the human') "autopilot: human text in the PR body kept ($prBody2)"
    Check (([regex]::Matches($prBody2, '<!-- relay:spec 004 -->')).Count -eq 1 -and $prBody2 -match '## 005 - Next') 'autopilot: spec sections replaced, not duplicated'
    $agentLines = @(Get-Content $env:RELAY_STUB_LOG | Select-Object -Skip $before)
    Check (@($agentLines | Where-Object { $_ -like 'copilot|*' -or $_ -like 'claude|*' }).Count -eq 0) 'autopilot: a second run starts no agent'
    Check ($out -match 'all tasks done') 'autopilot: a second run reports all tasks done'
    Check (@($agentLines | Where-Object { $_ -like 'gh|pr edit|*' }).Count -ge 1) 'autopilot: an open pull request is edited'

    $stopSpec = "# 007 - Stop`n`n**Status:** approved`n`n## Tasks`n`n### [ ] Task 1 - Never good`n`n- **Files:** ``task1.txt`` (modify)`n- **Do:** write it`n- **Tests at:** the file`n- **Acceptance:**`n  - [ ] works`n"
    [System.IO.File]::WriteAllText((Join-Path $repo 'docs/specs/007-stop.md'), $stopSpec, $utf8)
    Invoke-Git add -A | Out-Null
    Invoke-Git commit -q -m 'spec 007' | Out-Null
    Invoke-Git push -q | Out-Null
    $before = @(Get-Content $env:RELAY_STUB_LOG).Count
    $env:RELAY_STUB_VERDICT = 'changes'
    # Windows PowerShell 5.1 turns the child's stderr into errors under 'Stop'.
    $oldEap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try {
        $out = (& $psExe -NoProfile -File $relay autopilot 007 2>&1 | ForEach-Object { "$_" }) -join "`n"
        $code = $LASTEXITCODE
    } finally { $ErrorActionPreference = $oldEap }
    $env:RELAY_STUB_VERDICT = ''
    Check ($code -ne 0) 'autopilot: exit code 1 when a task stops'
    Check ($out -match 'stopped at task 1 of spec 007') "autopilot: stop reason shown ($out)"
    Check ($out -match 'compare/main\.\.\.autopilot') 'autopilot: compare link without a logged-in gh'
    $agentLines = @(Get-Content $env:RELAY_STUB_LOG | Select-Object -Skip $before)
    Check (@($agentLines | Where-Object { $_ -like 'claude|review|*' -and $_ -notlike '*lessons-input*' }).Count -eq 3) 'autopilot: first review plus two feedback rounds'
    Check (@($agentLines | Where-Object { $_ -like 'claude|review|*lessons-input*' }).Count -eq 1) 'autopilot: a stopped run asks for its lessons once'
    Check (@($agentLines | Where-Object { $_ -like 'copilot|build|*Apply*feedback*' -or $_ -like 'copilot|build|*apply the feedback*' }).Count -eq 2) 'autopilot: feedback goes to new build sessions'
    Check (Test-Path (Join-Path $tmp 'demo-007-t1')) 'autopilot: worktree kept after a stop'
    Invoke-Git fetch -q origin | Out-Null
    $apQuestions = (Invoke-Git show origin/autopilot:docs/autopilot/QUESTIONS.md) -join "`n"
    Check ($apQuestions -match '007-t1: stopped') 'autopilot: stop recorded in QUESTIONS.md'
    Check (-not (Test-Path $lockFile)) 'autopilot: lock removed after a stop'
    # Spec 006: the feedback of a stopped task is on the integration branch.
    $fbRaw = @(Invoke-Git show origin/autopilot:docs/autopilot/feedback.jsonl | Where-Object { $_ })
    $fbStop = @($fbRaw | ForEach-Object { $_ | ConvertFrom-Json } | Where-Object { $_.spec -eq '007' })
    Check ($fbStop.Count -eq 2 -and $fbStop[0].round -eq 1 -and $fbStop[1].round -eq 2) "feedback: a stopped task leaves one line per round ($($fbStop.Count))"
    Check (@($fbStop | Where-Object { $_.kind -eq 'review' -and $_.task -eq 1 -and ([string]$_.text).StartsWith('Feedback for the build agent') }).Count -eq 2) 'feedback: review lines start at the feedback section'
    Check (@($fbRaw | Select-Object -Unique).Count -eq $fbRaw.Count) 'feedback: every line once'
    Check (-not (Test-Path (Join-Path $tmp 'demo-007-t1/.relay/feedback-pending.jsonl'))) 'feedback: nothing pending after a stop'

    # Push modes task and end, each on its own branch (specs 004 and 005: 3 tasks).
    $configPath = Join-Path $repo 'relay.config.json'
    $savedConfig = Read-Text $configPath
    foreach ($mode in @('task', 'end', 'sometimes')) {
        $config = $savedConfig | ConvertFrom-Json
        $config.autopilot | Add-Member -NotePropertyName push -NotePropertyValue $mode -Force
        [System.IO.File]::WriteAllText($configPath, ($config | ConvertTo-Json -Depth 10), $utf8)
        if ($mode -eq 'sometimes') {
            $before = @(Get-Content $env:RELAY_STUB_LOG).Count
            $msg = Get-ThrownMessage { & $relay autopilot '004' -Branch 'ap-bad' }
            Check ($msg -like '*task, spec, end*') "autopilot refuses an unknown push mode ($msg)"
            Check (@(Get-Content $env:RELAY_STUB_LOG).Count -eq $before) 'autopilot: no agent with an unknown push mode'
            continue
        }
        & $relay autopilot '004,005' -Branch "ap-$mode" | Out-Null
        $pushes = @(Invoke-Git -C $origin reflog show --format=%H "refs/heads/ap-$mode").Count
        $expected = 3; if ($mode -eq 'end') { $expected = 1 }
        Check ($pushes -eq $expected) "autopilot push ${mode}: $expected push(es) ($pushes)"
    }
    # push end: a run that stops still pushes the tasks finished before.
    $config = $savedConfig | ConvertFrom-Json
    $config.autopilot | Add-Member -NotePropertyName push -NotePropertyValue 'end' -Force
    [System.IO.File]::WriteAllText($configPath, ($config | ConvertTo-Json -Depth 10), $utf8)
    $env:RELAY_STUB_CHANGES_SPEC = '007'
    $oldEap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try { & $psExe -NoProfile -File $relay autopilot '005,007' -Branch 'ap-endstop' 2>&1 | Out-Null } finally { $ErrorActionPreference = $oldEap }
    $env:RELAY_STUB_CHANGES_SPEC = ''
    Invoke-Git fetch -q origin | Out-Null
    $subjects = (Invoke-Git log --format=%s origin/ap-endstop) -join "`n"
    Check ($subjects -match 'Next step \(spec 005, task 1\)') 'autopilot push end: finished task pushed although the run stopped'
    [System.IO.File]::WriteAllText($configPath, $savedConfig, $utf8)

    # --- feedback of the rounds is kept (spec 006) -------------------------------------
    Write-Host ''
    Write-Host '# feedback records'
    foreach ($n in @('090', '091', '092', '093', '094', '095')) {
        $fbSpec = "# $n - Feedback`n`n**Status:** approved`n`n## Tasks`n`n### [ ] Task 1 - Needs a round`n`n- **Files:** ``task1.txt`` (modify)`n- **Do:** write it`n- **Tests at:** the file`n- **Acceptance:**`n  - [ ] works`n"
        [System.IO.File]::WriteAllText((Join-Path $repo "docs/specs/$n-feedback.md"), $fbSpec, $utf8)
    }
    Invoke-Git add -A | Out-Null
    Invoke-Git commit -q -m 'specs 090 and 091' | Out-Null
    Invoke-Git push -q | Out-Null
    $config = $savedConfig | ConvertFrom-Json
    $config | Add-Member -NotePropertyName lessons -NotePropertyValue ([pscustomobject]@{ maxFeedbackChars = 20; auto = 'never' }) -Force
    [System.IO.File]::WriteAllText($configPath, ($config | ConvertTo-Json -Depth 10), $utf8)
    # The check fails once, then passes: one line of kind check, cut to 20 characters.
    $before = @(Get-Content $env:RELAY_STUB_LOG).Count
    $env:RELAY_STUB_CHECK_ONCE = Join-Path $tmp 'check-once-090'
    & $relay autopilot '090' -Branch 'ap-fb' | Out-Null
    $env:RELAY_STUB_CHECK_ONCE = ''
    $agentLines = @(Get-Content $env:RELAY_STUB_LOG | Select-Object -Skip $before)
    Check (@($agentLines | Where-Object { $_ -like 'copilot|build|*' }).Count -eq 2) 'feedback: the failing check starts a second build'
    Check (@($agentLines | Where-Object { $_ -like '*lessons-input*' }).Count -eq 0) 'lessons auto never: no lessons agent after a feedback round'
    Invoke-Git fetch -q origin | Out-Null
    $fbLines = @(Invoke-Git show origin/ap-fb:docs/autopilot/feedback.jsonl | Where-Object { $_ })
    $fb = @($fbLines | ForEach-Object { $_ | ConvertFrom-Json })
    Check ($fb.Count -eq 1) "feedback: one line for one check round ($($fb.Count))"
    Check ($fb.Count -eq 1 -and $fb[0].kind -eq 'check' -and $fb[0].spec -eq '090' -and $fb[0].task -eq 1 -and $fb[0].round -eq 1 -and $fb[0].command -eq 'checkcmd test' -and $fb[0].branch -eq 'ap-fb') "feedback: kind, spec, task, round and command recorded ($($fbLines -join ' '))"
    Check ($fb.Count -eq 1 -and ([string]$fb[0].text).EndsWith(' [cut]') -and ([string]$fb[0].text).Length -eq 26) 'feedback: a long text is cut to maxFeedbackChars'
    # keepFeedback false: nothing is written.
    $config = $savedConfig | ConvertFrom-Json
    $config | Add-Member -NotePropertyName lessons -NotePropertyValue ([pscustomobject]@{ keepFeedback = $false }) -Force
    [System.IO.File]::WriteAllText($configPath, ($config | ConvertTo-Json -Depth 10), $utf8)
    $out = (& $relay autopilot '091' -Branch 'ap-nofb' -DryRun 6>&1 | ForEach-Object { "$_" }) -join "`n"
    Check ($out -match 'not kept') 'feedback: -DryRun says when feedback is not kept'
    $env:RELAY_STUB_CHECK_ONCE = Join-Path $tmp 'check-once-091'
    & $relay autopilot '091' -Branch 'ap-nofb' | Out-Null
    $env:RELAY_STUB_CHECK_ONCE = ''
    Invoke-Git fetch -q origin | Out-Null
    $subjects = (Invoke-Git log --format=%s origin/ap-nofb) -join "`n"
    Check ($subjects -match 'Needs a round \(spec 091, task 1\)') 'feedback off: the task still ships after its round'
    $msg = Get-ThrownMessage { Invoke-Git cat-file -e 'origin/ap-nofb:docs/autopilot/feedback.jsonl' }
    Check ($msg -ne '') 'feedback off: no feedback.jsonl with keepFeedback false'
    [System.IO.File]::WriteAllText($configPath, $savedConfig, $utf8)

    # --- relay lessons (spec 006) --------------------------------------------------------
    Write-Host ''
    Write-Host '# lessons'
    $before = @(Get-Content $env:RELAY_STUB_LOG).Count
    $out = (& $relay lessons -Branch 'ap-fb' 6>&1 | ForEach-Object { "$_" }) -join "`n"
    $agentLines = @(Get-Content $env:RELAY_STUB_LOG | Select-Object -Skip $before)
    Check (@($agentLines | Where-Object { $_ -like 'claude|review|*lessons-input*' }).Count -eq 1) "lessons: the review role is asked once ($out)"
    Invoke-Git fetch -q origin | Out-Null
    $lessonsText = (Invoke-Git show origin/ap-fb:docs/autopilot/LESSONS.md) -join "`n"
    Check ($lessonsText -match '(?m)^## Run \S+ \(\d{4}-\d{2}-\d{2}\)$') "lessons: a section for the run ($lessonsText)"
    Check ($lessonsText -match 'Tasks: 1 \(shipped 1, stopped 0, at a gate 0\)' -and $lessonsText -match 'Tasks with feedback rounds: 1' -and $lessonsText -match 'Feedback rounds: 1 \(check 1, review 0\)' -and $lessonsText -match "'checkcmd test' \(1\)") 'lessons: the numbers of the run'
    Check ($lessonsText -match '(?m)^### L1 - Run the check' -and $lessonsText -notmatch 'Here are the lessons') 'lessons: the lesson headings of the answer, without its preamble'
    $subject = (Invoke-Git log -1 --format=%s origin/ap-fb | Select-Object -First 1)
    Check ($subject -like 'docs(autopilot): lessons of run *') "lessons: committed and pushed on the integration branch ($subject)"
    $touched = @(Invoke-Git show --name-only --format= origin/ap-fb | Where-Object { $_ })
    Check ($touched.Count -ge 1 -and @($touched | Where-Object { $_ -notlike 'docs/autopilot/*' }).Count -eq 0) "lessons: the commit touches only the log folder ($($touched -join ' '))"
    $fbDir = Join-Path $tmp 'demo-ap-fb'
    Check (-not ((Invoke-Git -C $fbDir status --porcelain) -join '').Trim()) 'lessons: the integration worktree is clean'
    Check (-not (Test-Path (Join-Path $fbDir '.relay/lessons-input.md'))) 'lessons: the input file is removed'
    # An answer without lesson headings is kept; the section is replaced, not added.
    $env:RELAY_STUB_LESSONS = 'bad'
    $msg = Get-ThrownMessage { & $relay lessons -Branch 'ap-fb' 3>&1 6>&1 }
    $env:RELAY_STUB_LESSONS = ''
    Check ($msg -eq '') "lessons: an unparsed answer is no error ($msg)"
    Invoke-Git fetch -q origin | Out-Null
    $lessonsText = (Invoke-Git show origin/ap-fb:docs/autopilot/LESSONS.md) -join "`n"
    Check ($lessonsText -match '### Unparsed answer' -and $lessonsText -match 'I have some thoughts') 'lessons: an answer without headings goes under Unparsed answer'
    Check (([regex]::Matches($lessonsText, '(?m)^## Run ')).Count -eq 1) 'lessons: a second call replaces the section of the run'
    # A run without feedback rounds: numbers only, no agent.
    $before = @(Get-Content $env:RELAY_STUB_LOG).Count
    & $relay lessons -Branch 'ap-task' | Out-Null
    $agentLines = @(Get-Content $env:RELAY_STUB_LOG | Select-Object -Skip $before)
    Check (@($agentLines | Where-Object { $_ -like 'copilot|*' -or $_ -like 'claude|*' }).Count -eq 0) 'lessons: no agent without feedback rounds'
    Invoke-Git fetch -q origin | Out-Null
    $lessonsText = (Invoke-Git show origin/ap-task:docs/autopilot/LESSONS.md) -join "`n"
    Check ($lessonsText -match 'No feedback rounds in this run\.' -and $lessonsText -match 'Tasks: 3 \(shipped 3') "lessons: a run without rounds gets numbers only ($lessonsText)"
    $msg = Get-ThrownMessage { & $relay lessons -Branch 'ap-fb' -Run 'nope' }
    Check ($msg -like '*not found*') "lessons: an unknown run is refused ($msg)"
    $msg = Get-ThrownMessage { & $relay lessons -Branch 'no-such-branch' }
    Check ($msg -like '*no integration branch*') "lessons: a missing branch is refused ($msg)"

    # --- lessons at the end of a run, gate for the agent setup (spec 006) -----------------
    Write-Host ''
    Write-Host '# lessons in autopilot'
    $before = @(Get-Content $env:RELAY_STUB_LOG).Count
    $env:RELAY_STUB_CHECK_ONCE = Join-Path $tmp 'check-once-092'
    & $relay autopilot '092' -Branch 'ap-les' | Out-Null
    $env:RELAY_STUB_CHECK_ONCE = ''
    $agentLines = @(Get-Content $env:RELAY_STUB_LOG | Select-Object -Skip $before)
    Check (@($agentLines | Where-Object { $_ -like 'claude|review|*lessons-input*' }).Count -eq 1) 'autopilot lessons: asked once after a run with a feedback round'
    Invoke-Git fetch -q origin | Out-Null
    $lessonsText = (Invoke-Git show origin/ap-les:docs/autopilot/LESSONS.md) -join "`n"
    Check ($lessonsText -match '(?m)^### L1 - Run the check' -and $lessonsText -match 'Feedback rounds: 1 \(check 1, review 0\)') "autopilot lessons: LESSONS.md on the integration branch ($lessonsText)"
    $prText = (Invoke-Git show origin/ap-les:docs/autopilot/PULL_REQUEST.md) -join "`n"
    Check ($prText -match '<!-- relay:lessons -->' -and $prText -match '\*\*L1 - Run the check before handing over\*\*' -and $prText -match '  - Kind: rule' -and $prText -match 'Nothing here is applied automatically') "autopilot lessons: a lessons block in the pull request text ($prText)"
    $pushes = @(Invoke-Git -C $origin reflog show --format=%H 'refs/heads/ap-les').Count
    Check ($pushes -eq 1) "autopilot lessons: they go out with the run's last push ($pushes)"
    # Run ids have a resolution of one second; stub runs are faster than that.
    Start-Sleep -Milliseconds 1100
    $before = @(Get-Content $env:RELAY_STUB_LOG).Count
    & $relay autopilot '093' -Branch 'ap-les' | Out-Null
    $agentLines = @(Get-Content $env:RELAY_STUB_LOG | Select-Object -Skip $before)
    Check (@($agentLines | Where-Object { $_ -like '*lessons-input*' }).Count -eq 0) 'autopilot lessons: no agent after a run without feedback rounds'
    Invoke-Git fetch -q origin | Out-Null
    $lessonsText = (Invoke-Git show origin/ap-les:docs/autopilot/LESSONS.md) -join "`n"
    Check (([regex]::Matches($lessonsText, '(?m)^## Run ')).Count -eq 1) 'autopilot lessons: no section for a run without feedback rounds'
    # A failing lessons agent never fails the run.
    $env:RELAY_STUB_CHECK_ONCE = Join-Path $tmp 'check-once-094'
    $env:RELAY_STUB_LESSONS = 'fail'
    $msg = Get-ThrownMessage { & $relay autopilot '094' -Branch 'ap-lesfail' 3>&1 6>&1 }
    $env:RELAY_STUB_CHECK_ONCE = ''; $env:RELAY_STUB_LESSONS = ''
    Check ($msg -eq '') "autopilot lessons: a failing lessons agent does not fail the run ($msg)"
    Invoke-Git fetch -q origin | Out-Null
    $apQuestions = (Invoke-Git show origin/ap-lesfail:docs/autopilot/QUESTIONS.md) -join "`n"
    Check ($apQuestions -match 'lessons: failed') "autopilot lessons: the failure is in QUESTIONS.md ($apQuestions)"
    $subjects = (Invoke-Git log --format=%s origin/ap-lesfail) -join "`n"
    Check ($subjects -match 'Needs a round \(spec 094, task 1\)') 'autopilot lessons: the task shipped although the lessons failed'
    # An unknown mode stops the run before any agent starts.
    $config = $savedConfig | ConvertFrom-Json
    $config | Add-Member -NotePropertyName lessons -NotePropertyValue ([pscustomobject]@{ auto = 'sometimes' }) -Force
    [System.IO.File]::WriteAllText($configPath, ($config | ConvertTo-Json -Depth 10), $utf8)
    $before = @(Get-Content $env:RELAY_STUB_LOG).Count
    $msg = Get-ThrownMessage { & $relay autopilot '095' -Branch 'ap-lesbad' }
    Check ($msg -like '*onFeedback, always, never*') "autopilot refuses an unknown lessons mode ($msg)"
    Check (@(Get-Content $env:RELAY_STUB_LOG).Count -eq $before) 'autopilot: no agent with an unknown lessons mode'

    # The gate for the agent setup, with the gates of the generic preset.
    $presetsOk = $true
    foreach ($presetFile in @(Get-ChildItem (Join-Path $relayRoot 'presets') -Filter '*.json')) {
        $preset = Read-Text $presetFile.FullName | ConvertFrom-Json
        if (@($preset.gates | Where-Object { $_.name -eq 'agent-setup' }).Count -ne 1) { $presetsOk = $false }
    }
    Check $presetsOk 'presets: every preset has one agent-setup gate'
    $generic = Read-Text (Join-Path $relayRoot 'presets/generic.json') | ConvertFrom-Json
    $config = $savedConfig | ConvertFrom-Json
    $config | Add-Member -NotePropertyName gates -NotePropertyValue @($generic.gates) -Force
    [System.IO.File]::WriteAllText($configPath, ($config | ConvertTo-Json -Depth 10), $utf8)
    $oldEap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try {
        $out = (& $psExe -NoProfile -File $relay doctor 2>&1 | ForEach-Object { "$_" }) -join "`n"
        $env:RELAY_STUB_MOVE = 'AGENTS.md|AGENTS-moved.md'
        & $psExe -NoProfile -File $relay autopilot 095 -Branch 'ap-gate' 2>&1 | Out-Null
        $code = $LASTEXITCODE
    } finally { $ErrorActionPreference = $oldEap; $env:RELAY_STUB_MOVE = '' }
    Check ($out -match 'gates cover the agent setup') "doctor: the generic preset covers the agent setup ($out)"
    Check ($code -eq 3) "gate agent-setup: a task that changes AGENTS.md waits (exit code $code)"
    Invoke-Git fetch -q origin | Out-Null
    $apQuestions = (Invoke-Git show origin/ap-gate:docs/autopilot/QUESTIONS.md) -join "`n"
    Check ($apQuestions -match '095-t1: gate agent-setup') "gate agent-setup: recorded in QUESTIONS.md ($apQuestions)"
    # Approved, the kept task ships (and nothing waits at a gate for the tests below).
    & $relay approve '095-t1' -By 'smoke' | Out-Null
    & $relay autopilot '095' -Branch 'ap-gate' | Out-Null
    Invoke-Git fetch -q origin | Out-Null
    $subjects = (Invoke-Git log --format=%s origin/ap-gate) -join "`n"
    Check ($subjects -match 'Needs a round \(spec 095, task 1\)') 'gate agent-setup: the approved task ships'
    $config.gates = @([pscustomobject]@{ name = 'other'; paths = @('nothing.txt') })
    [System.IO.File]::WriteAllText($configPath, ($config | ConvertTo-Json -Depth 10), $utf8)
    $oldEap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try { $out = (& $psExe -NoProfile -File $relay doctor 2>&1 | ForEach-Object { "$_" }) -join "`n" } finally { $ErrorActionPreference = $oldEap }
    Check ($out -match 'WARN\s+no gate covers the agent setup') "doctor warns when no gate covers the agent setup ($out)"
    [System.IO.File]::WriteAllText($configPath, $savedConfig, $utf8)
    $config = $savedConfig | ConvertFrom-Json

    # --- queue ----------------------------------------------------------------------
    Write-Host ''
    Write-Host '# queue'
    # One-task specs; the stub build writes task1.txt, which main already has.
    function New-OneTaskSpec([string]$number, [string]$title) {
        $text = "# $number - $title`n`n**Status:** approved`n`n## Tasks`n`n### [ ] Task 1 - $title step`n`n- **Files:** ``task1.txt`` (modify)`n- **Do:** write it`n- **Tests at:** the file`n- **Acceptance:**`n  - [ ] works`n`n## Implementation notes`n"
        [System.IO.File]::WriteAllText((Join-Path $repo "docs/specs/$number-$($title.ToLower()).md"), $text, $utf8)
    }
    New-OneTaskSpec '013' 'Qa'; New-OneTaskSpec '014' 'Qb'; New-OneTaskSpec '015' 'Qc'; New-OneTaskSpec '016' 'Qd'
    Invoke-Git add -A | Out-Null
    Invoke-Git commit -q -m 'queue specs' | Out-Null
    Invoke-Git push -q | Out-Null
    $queueFile = Join-Path $repo '.relay/queue.json'
    function Get-QueueJobs { return @((Read-Text $queueFile | ConvertFrom-Json).jobs) }
    & $relay queue add '013' -Branch 'q-a' | Out-Null
    & $relay queue add '014' -Branch 'q-b' | Out-Null
    $qText = (& $relay state -Json) -join "`n"
    $qState = $qText | ConvertFrom-Json
    # Raw text: PowerShell 7 would turn the time back into a DateTime.
    Check (@($qState.queue).Count -eq 2 -and @($qState.queue)[0].state -eq 'waiting' -and @(@($qState.queue)[0].specs) -contains '013' -and $qText -match '"added":"\d{4}-\d{2}-\d{2}T') 'state: the queue with ISO times'
    $out = (& $relay queue 6>&1 | ForEach-Object { "$_" }) -join "`n"
    Check ($out -match '1\s+waiting\s+q-a\s+013' -and $out -match '2\s+waiting\s+q-b\s+014') "queue lists two waiting jobs ($out)"
    $msg = Get-ThrownMessage { & $relay queue add '013' -Branch 'main' }
    Check ($msg -like '*never on main*') "queue add refuses main ($msg)"
    $msg = Get-ThrownMessage { & $relay queue add '013' -Branch '--force' }
    Check ($msg -like '*Not a usable branch name*') "queue add refuses a branch that looks like an option ($msg)"
    $msg = Get-ThrownMessage { & $relay autopilot '013' -Branch 'a..b' }
    Check ($msg -like '*Not a usable branch name*') "autopilot refuses an unusable branch name ($msg)"
    # While a run holds a lock, queue run starts nothing.
    $qLock = Join-Path $repo '.relay/autopilot-q-a.lock'
    [System.IO.File]::WriteAllText($qLock, ('{"pid":' + $PID + ',"branch":"q-a","started":"2026-12-09T06:00:00+01:00","host":"' + [Environment]::MachineName + '"}'), $utf8)
    $before = @(Get-Content $env:RELAY_STUB_LOG).Count
    $out = (& $relay queue run 6>&1 | ForEach-Object { "$_" }) -join "`n"
    Check ($out -match 'active on q-a' -and @(Get-Content $env:RELAY_STUB_LOG).Count -eq $before) "queue run does nothing while a lock is held ($out)"
    Check ((Get-QueueJobs)[0].state -eq 'waiting') 'queue: job 1 still waiting while the lock is held'
    Remove-Item $qLock
    # A job marked running by a live process (before it takes the lock) is left alone.
    $q = Read-Text $queueFile | ConvertFrom-Json
    $q.jobs[0].state = 'running'
    $q.jobs[0] | Add-Member -NotePropertyName pid -NotePropertyValue $PID -Force
    $q.jobs[0] | Add-Member -NotePropertyName host -NotePropertyValue ([Environment]::MachineName) -Force
    [System.IO.File]::WriteAllText($queueFile, ($q | ConvertTo-Json -Depth 6), $utf8)
    $out = (& $relay queue run 6>&1 | ForEach-Object { "$_" }) -join "`n"
    Check ($out -match 'Job 1 is running' -and @(Get-Content $env:RELAY_STUB_LOG).Count -eq $before) "queue run leaves a job with a live process alone ($out)"
    # Its process gone: the job runs again on the next call.
    $q.jobs[0].pid = 2147483000
    [System.IO.File]::WriteAllText($queueFile, ($q | ConvertTo-Json -Depth 6), $utf8)
    $out = (& $relay queue run 6>&1 | ForEach-Object { "$_" }) -join "`n"
    Check ($out -match 'process is gone; running it again') "queue run restarts a job whose process is gone ($out)"
    $jobs = Get-QueueJobs
    Check ($jobs[0].state -eq 'done' -and $jobs[1].state -eq 'waiting') "queue run: first job done, second waiting ($($jobs[0].state), $($jobs[1].state))"
    & $relay queue run | Out-Null
    $jobs = Get-QueueJobs
    Check ($jobs[1].state -eq 'done') "queue run: second job done on the next call ($($jobs[1].state))"
    Invoke-Git fetch -q origin | Out-Null
    Check (((Invoke-Git log --format=%s origin/q-a) -join "`n") -match 'Qa step \(spec 013, task 1\)' -and ((Invoke-Git log --format=%s origin/q-b) -join "`n") -match 'Qb step \(spec 014, task 1\)') 'queue: both jobs pushed their branch'
    # A job that stops ends as stopped; the next job still runs on the next call.
    & $relay queue add '015' -Branch 'q-c' | Out-Null
    & $relay queue add '016' -Branch 'q-d' | Out-Null
    $env:RELAY_STUB_CHANGES_SPEC = '015'
    $oldEap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try { & $psExe -NoProfile -File $relay queue run 2>&1 | Out-Null; $code = $LASTEXITCODE } finally { $ErrorActionPreference = $oldEap }
    $env:RELAY_STUB_CHANGES_SPEC = ''
    $jobs = Get-QueueJobs
    Check ($jobs[2].state -eq 'stopped' -and $jobs[2].reason -match 'stopped at task 1 of spec 015' -and $code -eq 1) "queue: a stopped job ends as stopped with its reason ($($jobs[2].state), $code)"
    & $relay queue run | Out-Null
    Check ((Get-QueueJobs)[3].state -eq 'done') 'queue: the next job runs after a stopped one'
    $out = (& $relay queue run 6>&1 | ForEach-Object { "$_" }) -join "`n"
    Check ($out -match 'No waiting job') "queue run without waiting jobs ($out)"
    & $relay queue add '013' -Branch 'q-e' | Out-Null
    & $relay queue remove '5' | Out-Null
    Check (@(Get-QueueJobs | Where-Object { $_.id -eq '5' }).Count -eq 0) 'queue remove drops a waiting job'
    $out = (& $relay queue add '013' -Branch 'q-e' 6>&1 | ForEach-Object { "$_" }) -join "`n"
    Check ($out -match 'Queued job 6') "queue ids do not repeat after a remove ($out)"
    & $relay queue remove '6' | Out-Null
    $msg = Get-ThrownMessage { & $relay queue remove '1' }
    Check ($msg -like '*only waiting jobs*') "queue remove refuses a finished job ($msg)"

    # --- gates ----------------------------------------------------------------------
    Write-Host ''
    Write-Host '# gates'
    Check (@($config.gates | Where-Object { $_.name -eq 'dependencies' -and @($_.paths) -contains 'Cargo.toml' }).Count -eq 1) 'preset rust ships a dependencies gate'
    New-OneTaskSpec '017' 'Gated'; New-OneTaskSpec '018' 'Free'; New-OneTaskSpec '019' 'Qgate'
    Invoke-Git add -A | Out-Null
    Invoke-Git commit -q -m 'gate specs' | Out-Null
    Invoke-Git push -q | Out-Null
    $savedConfig = Read-Text $configPath
    $config = $savedConfig | ConvertFrom-Json
    # The stub build ticks the spec, so a gate on the spec file trips.
    $config | Add-Member -NotePropertyName gates -NotePropertyValue @([pscustomobject]@{ name = 'specgate'; paths = @('docs/specs/017-*.md', '**/019-*.md') }) -Force
    [System.IO.File]::WriteAllText($configPath, ($config | ConvertTo-Json -Depth 10), $utf8)
    function Invoke-RelayChild([string[]]$relayArgs) {
        $oldEap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
        try { $o = (& $psExe -NoProfile -File $relay @relayArgs 2>&1 | ForEach-Object { "$_" }) -join "`n"; return @{ code = $LASTEXITCODE; out = $o } }
        finally { $ErrorActionPreference = $oldEap }
    }
    $before = @(Get-Content $env:RELAY_STUB_LOG).Count
    $r = Invoke-RelayChild @('autopilot', '017,018', '-Branch', 'g1')
    Check ($r.code -eq 3) "gate: exit code 3 ($($r.code): $($r.out))"
    Invoke-Git fetch -q origin | Out-Null
    $gq = (Invoke-Git show origin/g1:docs/autopilot/QUESTIONS.md) -join "`n"
    Check ($gq -match '017-t1: gate specgate \(docs/specs/017-gated\.md\): waiting for approval') "gate: QUESTIONS.md names the gate and the files ($gq)"
    Check (((Invoke-Git log --format=%s origin/g1) -join "`n") -notmatch 'spec 017, task 1') 'gate: the task is not committed'
    Check (Test-Path (Join-Path $tmp 'demo-017-t1')) 'gate: worktree kept'
    $gState = (& $relay state -Json -Branch 'g1') -join "`n" | ConvertFrom-Json
    $gEntry = @($gState.gates) | Where-Object { $_.key -eq '017-t1' }
    Check ($gEntry -and -not $gEntry.approved -and @($gEntry.gates)[0].name -eq 'specgate' -and @(@($gEntry.gates)[0].files) -contains 'docs/specs/017-gated.md') 'state: the waiting gate with its files'
    Check (@($gState.questions | Where-Object { $_.key -eq '017-t1' -and $_.text -match 'waiting for approval' }).Count -eq 1) 'state: the gate line in questions'
    $r = Invoke-RelayChild @('autopilot', '017,018', '-Branch', 'g1')
    Check ($r.code -eq 3 -and $r.out -match 'relay approve 017-t1') "gate: without approval the next run waits again ($($r.code))"
    Check (@(Get-Content $env:RELAY_STUB_LOG | Select-Object -Skip $before | Where-Object { $_ -like 'copilot|build|*' }).Count -eq 1) 'gate: no second build while waiting'
    $msg = Get-ThrownMessage { & $relay approve '018-t1' }
    Check ($msg -like '*No gate is waiting for 018-t1*') "approve refuses a task without a gate ($msg)"
    & $relay approve '017-t1' -By 'Ann' | Out-Null
    $r = Invoke-RelayChild @('autopilot', '017,018', '-Branch', 'g1')
    Check ($r.code -eq 0) "gate: after approval the run goes on ($($r.code): $($r.out))"
    $agentLines = @(Get-Content $env:RELAY_STUB_LOG | Select-Object -Skip $before | Where-Object { $_ -like 'copilot|build|*' })
    Check ($agentLines.Count -eq 2 -and $agentLines[1] -like '*018-free.md*') "gate: approved task not built again, the next spec built ($($agentLines.Count))"
    Invoke-Git fetch -q origin | Out-Null
    $subjects = (Invoke-Git log --format=%s origin/g1) -join "`n"
    Check ($subjects -match 'Gated step \(spec 017, task 1\)' -and $subjects -match 'Free step \(spec 018, task 1\)') 'gate: approved task committed, task outside the gates as before'
    Check (((Invoke-Git show origin/g1:docs/autopilot/LOG.md) -join "`n") -match '017-t1 .*gate specgate approved by Ann') 'gate: LOG.md names who approved'
    $gRecs = @(Invoke-Git show origin/g1:docs/autopilot/runs.jsonl | Where-Object { $_ } | ForEach-Object { $_ | ConvertFrom-Json } | Where-Object { $_.spec -eq '017' })
    Check ($gRecs.Count -eq 2 -and $gRecs[0].result -eq 'gate' -and @($gRecs[0].gates) -contains 'specgate' -and $gRecs[1].result -eq 'shipped') "run record: a gate line, then the shipped line ($($gRecs.Count))"
    Check (-not (Test-Path (Join-Path $tmp 'demo-017-t1'))) 'gate: worktree removed after shipping'
    # In the queue: a gated job waits until it is approved and blocks the queue.
    & $relay queue add '019' -Branch 'g2' | Out-Null
    $r = Invoke-RelayChild @('queue', 'run')
    $gjob = @(Get-QueueJobs) | Where-Object { $_.branch -eq 'g2' }
    Check ($r.code -eq 3 -and $gjob.state -eq 'gate') "queue: a job at a gate is in state gate ($($r.code), $($gjob.state))"
    $out = (& $relay queue run 6>&1 | ForEach-Object { "$_" }) -join "`n"
    Check ($out -match 'waits at a gate: 019-t1') "queue run: a gated job waits ($out)"
    & $relay approve '019-t1' | Out-Null
    & $relay queue run | Out-Null
    $gjob = @(Get-QueueJobs) | Where-Object { $_.branch -eq 'g2' }
    Check ($gjob.state -eq 'done') "queue: after approval the gated job is done ($($gjob.state))"
    # Moving a gated file elsewhere still trips its gate (both sides of a rename count).
    New-OneTaskSpec '020' 'Mover'
    Invoke-Git add -A | Out-Null
    Invoke-Git commit -q -m 'mover spec' | Out-Null
    Invoke-Git push -q | Out-Null
    $config = Read-Text $configPath | ConvertFrom-Json
    $config.gates = @([pscustomobject]@{ name = 'old'; paths = @('task2.txt') }, [pscustomobject]@{ name = 'dirgate'; paths = @('nested/') })
    [System.IO.File]::WriteAllText($configPath, ($config | ConvertTo-Json -Depth 10), $utf8)
    $env:RELAY_STUB_MOVE = 'task2.txt|elsewhere.txt'
    $r = Invoke-RelayChild @('autopilot', '020', '-Branch', 'g3')
    $env:RELAY_STUB_MOVE = ''
    Check ($r.code -eq 3 -and $r.out -match 'gate old \(task2\.txt\)') "gate: a renamed gated file trips the gate ($($r.code))"
    # The kept worktree deleted: gate and approval are dropped, the task is built again.
    & $relay approve '020-t1' | Out-Null
    Invoke-Git worktree remove --force (Join-Path $tmp 'demo-020-t1') | Out-Null
    $before = @(Get-Content $env:RELAY_STUB_LOG).Count
    $r = Invoke-RelayChild @('autopilot', '020', '-Branch', 'g3')
    Check ($r.code -eq 0 -and $r.out -match 'worktree of 020-t1 is gone' -and @(Get-Content $env:RELAY_STUB_LOG | Select-Object -Skip $before | Where-Object { $_ -like 'copilot|build|*' }).Count -eq 1) "gate: a deleted worktree is built again ($($r.code))"
    Check (-not ((Read-Text (Join-Path $repo '.relay/approvals.json')) -match '020-t1')) 'gate: the old approval is dropped with its worktree'

    # --- question channel ------------------------------------------------------------
    Write-Host ''
    Write-Host '# question channel'
    # A stub notify command: logs what it gets on standard input as one line.
    [System.IO.File]::WriteAllText((Join-Path $bin 'notifycmd.ps1'), "`$text = (@(`$input) -join ' ') -replace '\r?\n', ' '`nAdd-Content -Path `$env:RELAY_STUB_LOG -Value ""notify|`$(`$args -join ' ')|`$text""`n", $utf8)
    New-OneTaskSpec '021' 'Chan'; New-OneTaskSpec '022' 'Nogh'
    $askSpec = "# 023 - Ask`n`n**Status:** approved`n`n## Tasks`n`n### [ ] Task 1 - Ask step`n`n- **Files:** ``task1.txt`` (modify)`n- **Do:** write it`n- **Tests at:** the file`n- **Acceptance:**`n  - [ ] works`n`n## Open questions`n`n- **Which port?** Recommendation: 8080.`n`n## Implementation notes`n"
    [System.IO.File]::WriteAllText((Join-Path $repo 'docs/specs/023-ask.md'), $askSpec, $utf8)
    [System.IO.File]::WriteAllText((Join-Path $repo 'docs/specs/024-wait.md'), ($askSpec -replace '023 - Ask', '024 - Wait' -replace 'Ask step', 'Wait step'), $utf8)
    Invoke-Git add -A | Out-Null
    Invoke-Git commit -q -m 'channel specs' | Out-Null
    Invoke-Git push -q | Out-Null
    $config = Read-Text $configPath | ConvertFrom-Json
    $config.gates = @([pscustomobject]@{ name = 'specgate'; paths = @('docs/specs/021-*.md', 'docs/specs/022-*.md') })
    $config | Add-Member -NotePropertyName notify -NotePropertyValue ([pscustomobject]@{ command = 'notifycmd topic'; answerHours = 12 }) -Force
    [System.IO.File]::WriteAllText($configPath, ($config | ConvertTo-Json -Depth 10), $utf8)
    $comments = Join-Path $tmp 'comments.json'
    [System.IO.File]::WriteAllText($comments, '[]', $utf8)
    $env:RELAY_STUB_GH = 'ok'; $env:RELAY_STUB_GH_COMMENTS = $comments
    $before = @(Get-Content $env:RELAY_STUB_LOG).Count
    & $relay queue add '021' -Branch 'c1' | Out-Null
    $r = Invoke-RelayChild @('queue', 'run')
    $lines = @(Get-Content $env:RELAY_STUB_LOG | Select-Object -Skip $before)
    $issues = @($lines | Where-Object { $_ -like 'gh|issue create|*' })
    $commentLines = @($lines | Where-Object { $_ -like 'gh|issue comment|7|*' })
    $notifyLines = @($lines | Where-Object { $_ -like 'notify|topic|*' })
    Check ($r.code -eq 3 -and $issues.Count -eq 1 -and $issues[0] -like '*--title relay: c1 021*--label relay*') "channel: a gate stop creates one issue ($($issues -join ' / '))"
    Check ($commentLines.Count -eq 1 -and $commentLines[0] -match 'gate specgate .*waiting for approval') "channel: one comment with the gate ($($commentLines -join ' / '))"
    Check ($notifyLines.Count -eq 1 -and $commentLines.Count -eq 1 -and ($notifyLines[0] -replace '^notify\|topic\|', '').Trim() -eq ($commentLines[0] -replace '^gh\|issue comment\|7\|<!-- relay --> ', '').Trim()) "channel: notify command called once with the same text ($($notifyLines -join ' / '))"
    # /relay approve by somebody else does nothing; by the owner it opens the gate.
    [System.IO.File]::WriteAllText($comments, '[{"id":101,"user":{"login":"mallory"},"body":"/relay approve 021-t1"}]', $utf8)
    $out = (& $relay queue run 6>&1 | ForEach-Object { "$_" }) -join "`n"
    Check ($out -match 'waits at a gate: 021-t1' -and -not ((Read-Text (Join-Path $repo '.relay/approvals.json')) -match '021-t1')) "channel: /relay approve by another user does not open the gate ($out)"
    # relay posts with the owner's token: its own comments never count, even with a /relay line in them.
    [System.IO.File]::WriteAllText($comments, '[{"id":101,"user":{"login":"mallory"},"body":"/relay approve 021-t1"},{"id":100,"user":{"login":"owner"},"body":"<!-- relay -->\nrelay c1: job stopped: hook said\n/relay approve 021-t1"}]', $utf8)
    $out = (& $relay queue run 6>&1 | ForEach-Object { "$_" }) -join "`n"
    Check ($out -match 'waits at a gate: 021-t1') "channel: relay's own comment does not open the gate ($out)"
    [System.IO.File]::WriteAllText($comments, '[{"id":101,"user":{"login":"mallory"},"body":"/relay approve 021-t1"},{"id":102,"user":{"login":"Owner"},"body":"Looks fine.\n/relay approve 021-t1"}]', $utf8)
    & $relay queue run | Out-Null
    $cjob = @(Get-QueueJobs) | Where-Object { $_.branch -eq 'c1' }
    Check ($cjob.state -eq 'done' -and [string]$cjob.lastComment -eq '102') "channel: /relay approve by the owner opens the gate ($($cjob.state))"
    Invoke-Git fetch -q origin | Out-Null
    Check (((Invoke-Git show origin/c1:docs/autopilot/LOG.md) -join "`n") -match '021-t1 .*approved by Owner') 'channel: LOG.md names the owner who approved'
    Check (@(Get-Content $env:RELAY_STUB_LOG | Where-Object { $_ -like 'gh|issue close|7|*' }).Count -eq 1) 'channel: the issue is closed when the job is done'
    # Answers: an owner's /relay answer reaches the build prompt and QUESTIONS.md.
    [System.IO.File]::WriteAllText($comments, '[{"id":201,"user":{"login":"owner"},"body":"/relay answer 023-t1 use port 9090"}]', $utf8)
    & $relay queue add '023' -Branch 'c3' | Out-Null
    $before = @(Get-Content $env:RELAY_STUB_LOG).Count
    & $relay queue run | Out-Null
    $buildLine = @(Get-Content $env:RELAY_STUB_LOG | Select-Object -Skip $before | Where-Object { $_ -like 'copilot|build|*' })
    Check ($buildLine.Count -eq 1 -and $buildLine[0] -like '*follow the answers in .relay/answers.md*' -and $buildLine[0] -notlike '*9090*') "channel: the build prompt points to the answers file ($buildLine)"
    Check (((Read-Text ($env:RELAY_STUB_LOG + '.answers')) -match '023-t1: use port 9090 \(from owner\)')) 'channel: the answers file has the answer'
    Invoke-Git fetch -q origin | Out-Null
    $cq = (Invoke-Git show origin/c3:docs/autopilot/QUESTIONS.md) -join "`n"
    Check ($cq -match '(?s)023-t1: open question: \*\*Which port\?\*\* Recommendation: 8080\.\s*\n  - answer from owner \(.*\): use port 9090') "channel: the answer stands under its question ($cq)"
    $env:RELAY_STUB_GH = ''; $env:RELAY_STUB_GH_COMMENTS = ''
    # Without gh: the notify command still gets the gate, relay approve opens it.
    $before = @(Get-Content $env:RELAY_STUB_LOG).Count
    $r = Invoke-RelayChild @('autopilot', '022', '-Branch', 'c2')
    $lines = @(Get-Content $env:RELAY_STUB_LOG | Select-Object -Skip $before)
    Check ($r.code -eq 3 -and @($lines | Where-Object { $_ -like 'notify|*gate specgate*' }).Count -eq 1 -and @($lines | Where-Object { $_ -like 'gh|issue*' }).Count -eq 0) "channel without gh: notify only ($($lines -join ' / '))"
    & $relay approve '022-t1' | Out-Null
    $r = Invoke-RelayChild @('autopilot', '022', '-Branch', 'c2')
    Check ($r.code -eq 0) "channel without gh: relay approve opens the gate ($($r.code))"
    # An open question without an answer: the run waits, then builds the recommendation.
    $before = @(Get-Content $env:RELAY_STUB_LOG).Count
    $r = Invoke-RelayChild @('autopilot', '024', '-Branch', 'c4')
    $lines = @(Get-Content $env:RELAY_STUB_LOG | Select-Object -Skip $before)
    Check ($r.code -eq 0 -and $r.out -match 'waits for answers' -and @($lines | Where-Object { $_ -like 'copilot|build|*' }).Count -eq 0) "channel: an open question holds the build ($($r.out))"
    Check (@($lines | Where-Object { $_ -like 'notify|*open question*Which port*' }).Count -eq 1) 'channel: the open question is sent'
    $r = Invoke-RelayChild @('autopilot', '024', '-Branch', 'c4')
    Check (@(Get-Content $env:RELAY_STUB_LOG | Select-Object -Skip $before | Where-Object { $_ -like 'notify|*' }).Count -eq 1 -and $r.out -match 'waits for answers') 'channel: still waiting, asked only once'
    $config = Read-Text $configPath | ConvertFrom-Json
    $config.notify.answerHours = 0
    [System.IO.File]::WriteAllText($configPath, ($config | ConvertTo-Json -Depth 10), $utf8)
    $r = Invoke-RelayChild @('autopilot', '024', '-Branch', 'c4')
    Invoke-Git fetch -q origin | Out-Null
    Check ($r.code -eq 0 -and ((Invoke-Git log --format=%s origin/c4) -join "`n") -match 'Wait step \(spec 024, task 1\)') "channel: after answerHours the task is built ($($r.code))"
    Check (((Invoke-Git show origin/c4:docs/autopilot/QUESTIONS.md) -join "`n") -match '024-t1: no answer after 0 h: open questions built with their recommendation') 'channel: built with the recommendation and marked so'

    # --- budgets and stop switch -----------------------------------------------------
    Write-Host ''
    Write-Host '# budgets, stop'
    Check ($config.budget.maxTasks -eq 30) 'preset ships a budget'
    $twoTasks = "# 025 - Budget`n`n**Status:** approved`n`n## Tasks`n`n" +
        "### [ ] Task 1 - Budget one`n`n- **Files:** ``task1.txt`` (modify)`n- **Do:** write it`n- **Tests at:** the file`n- **Acceptance:**`n  - [ ] works`n`n" +
        "### [ ] Task 2 - Budget two`n`n- **Files:** ``task2.txt`` (modify)`n- **Do:** write it`n- **Tests at:** the file`n- **Acceptance:**`n  - [ ] works`n`n## Implementation notes`n"
    [System.IO.File]::WriteAllText((Join-Path $repo 'docs/specs/025-budget.md'), $twoTasks, $utf8)
    Invoke-Git add -A | Out-Null
    Invoke-Git commit -q -m 'budget spec' | Out-Null
    Invoke-Git push -q | Out-Null
    $config = Read-Text $configPath | ConvertFrom-Json
    $config.notify.command = ''
    $config | Add-Member -NotePropertyName budget -NotePropertyValue ([pscustomobject]@{ maxTasks = 1; maxMinutes = 0; maxPushes = 0; maxCostUsd = 0 }) -Force
    [System.IO.File]::WriteAllText($configPath, ($config | ConvertTo-Json -Depth 10), $utf8)
    $before = @(Get-Content $env:RELAY_STUB_LOG).Count
    $r = Invoke-RelayChild @('autopilot', '025', '-Branch', 'b1')
    Invoke-Git fetch -q origin | Out-Null
    $subjects = (Invoke-Git log --format=%s origin/b1) -join "`n"
    Check ($r.code -eq 4 -and @(Get-Content $env:RELAY_STUB_LOG | Select-Object -Skip $before | Where-Object { $_ -like 'copilot|build|*' }).Count -eq 1) "budget maxTasks 1: one task built, exit code 4 ($($r.code))"
    Check ($subjects -match 'Budget one \(spec 025, task 1\)' -and $subjects -notmatch 'spec 025, task 2') 'budget: the finished task is pushed'
    Check (((Invoke-Git show origin/b1:docs/autopilot/QUESTIONS.md) -join "`n") -match 'run stopped before the next task: budget maxTasks \(1\) reached after 1 task') 'budget: reason in QUESTIONS.md'
    $config.budget.maxTasks = 0
    [System.IO.File]::WriteAllText($configPath, ($config | ConvertTo-Json -Depth 10), $utf8)
    # Stop switch: no agent starts, the queue does nothing, until it is cleared.
    & $relay stop -By 'Ann' | Out-Null
    Check (Test-Path (Join-Path $repo '.relay/STOP')) 'relay stop writes .relay/STOP'
    $out = (& $relay status 6>&1 | ForEach-Object { "$_" }) -join "`n"
    Check ($out -match 'Stop switch set by Ann') "status shows the stop switch ($out)"
    $sState = (& $relay state -Json) -join "`n" | ConvertFrom-Json
    Check ($sState.stop -and $sState.stop.by -eq 'Ann') 'state: the stop switch'
    $before = @(Get-Content $env:RELAY_STUB_LOG).Count
    $r = Invoke-RelayChild @('autopilot', '025', '-Branch', 'b1')
    Check ($r.code -eq 4 -and $r.out -match 'stop switch set by Ann' -and @(Get-Content $env:RELAY_STUB_LOG).Count -eq $before) "stop: no agent starts, exit code 4 ($($r.code))"
    & $relay queue add '025' -Branch 'b1' | Out-Null
    $out = (& $relay queue run 6>&1 | ForEach-Object { "$_" }) -join "`n"
    Check ($out -match 'Stop switch is set' -and @(Get-Content $env:RELAY_STUB_LOG).Count -eq $before) "stop: queue run does nothing ($out)"
    & $relay stop -Clear | Out-Null
    Check (-not (Test-Path (Join-Path $repo '.relay/STOP'))) 'relay stop -Clear removes the switch'
    & $relay queue run | Out-Null
    Invoke-Git fetch -q origin | Out-Null
    Check (((Invoke-Git log --format=%s origin/b1) -join "`n") -match 'Budget two \(spec 025, task 2\)') 'stop cleared: the run goes on'
    # /relay stop by the owner pauses a queue job: it waits, and goes on after -Clear.
    [System.IO.File]::WriteAllText((Join-Path $repo 'docs/specs/026-pause.md'), ($twoTasks -replace '025 - Budget', '026 - Pause' -replace 'Budget (one|two)', 'Pause $1'), $utf8)
    Invoke-Git add -A | Out-Null
    Invoke-Git commit -q -m 'pause spec' | Out-Null
    Invoke-Git push -q | Out-Null
    [System.IO.File]::WriteAllText($comments, '[{"id":301,"user":{"login":"owner"},"body":"/relay stop"}]', $utf8)
    $env:RELAY_STUB_GH = 'ok'; $env:RELAY_STUB_GH_COMMENTS = $comments
    & $relay queue add '026' -Branch 'b2' | Out-Null
    $before = @(Get-Content $env:RELAY_STUB_LOG).Count
    $r = Invoke-RelayChild @('queue', 'run')
    $pjob = @(Get-QueueJobs) | Where-Object { $_.branch -eq 'b2' }
    Check ($r.code -eq 4 -and $pjob.state -eq 'waiting' -and (Test-Path (Join-Path $repo '.relay/STOP')) -and @(Get-Content $env:RELAY_STUB_LOG | Select-Object -Skip $before | Where-Object { $_ -like 'copilot|*' }).Count -eq 0) "stop by comment: the job waits, no agent ($($r.code), $($pjob.state))"
    $out = (& $relay queue run 6>&1 | ForEach-Object { "$_" }) -join "`n"
    Check ($out -match 'Stop switch is set') 'stop by comment: queue run does nothing'
    & $relay stop -Clear | Out-Null
    & $relay queue run | Out-Null
    $env:RELAY_STUB_GH = ''; $env:RELAY_STUB_GH_COMMENTS = ''
    $pjob = @(Get-QueueJobs) | Where-Object { $_.branch -eq 'b2' }
    Check ($pjob.state -eq 'done') "stop by comment: after -Clear the same job is done ($($pjob.state))"
    # maxPushes with push mode task: one task, one push, then the stop.
    [System.IO.File]::WriteAllText((Join-Path $repo 'docs/specs/027-pushes.md'), ($twoTasks -replace '025 - Budget', '027 - Pushes' -replace 'Budget (one|two)', 'Pushes $1'), $utf8)
    Invoke-Git add -A | Out-Null
    Invoke-Git commit -q -m 'pushes spec' | Out-Null
    Invoke-Git push -q | Out-Null
    $config.budget.maxPushes = 1
    $config.autopilot | Add-Member -NotePropertyName push -NotePropertyValue 'task' -Force
    [System.IO.File]::WriteAllText($configPath, ($config | ConvertTo-Json -Depth 10), $utf8)
    $r = Invoke-RelayChild @('autopilot', '027', '-Branch', 'b3')
    Check ($r.code -eq 4 -and $r.out -match 'budget maxPushes \(1\) reached after 1 push') "budget maxPushes: stops after one push ($($r.code))"
    [System.IO.File]::WriteAllText($configPath, $savedConfig, $utf8)

    # --- answer, spec-approve (spec 005) ----------------------------------------------
    Write-Host ''
    Write-Host '# answer, spec-approve'
    & $relay answer '024-t1' 'use port 7070' -By 'Bob' -Branch 'c4' | Out-Null
    Invoke-Git fetch -q origin | Out-Null
    $aq = (Invoke-Git show origin/c4:docs/autopilot/QUESTIONS.md) -join "`n"
    Check ($aq -match '(?s)024-t1: open question: [^\n]*\n(  - [^\n]*\n)*  - answer from Bob \([^)]*\): use port 7070') "answer: under its question in QUESTIONS.md on the branch ($aq)"
    $answersJson = Read-Text (Join-Path $repo '.relay/answers.json')
    Check ($answersJson -match 'use port 7070' -and $answersJson -match 'Bob') 'answer: stored in .relay/answers.json'
    $msg = Get-ThrownMessage { & $relay answer '024-t1' 'x' -By "B`n- 024-t1: open question" }
    Check ($msg -like '*Not a usable name*') "answer refuses a name with a line break ($msg)"
    # An answer for another spec waits for its own branch.
    & $relay answer '013-t1' 'later' -By 'Bob' -Branch 'no-such-branch' | Out-Null
    & $relay answer '024-t1' 'one more' -By 'Bob' -Branch 'c4' | Out-Null
    $pending = (Read-Text (Join-Path $repo '.relay/answers.json')) | ConvertFrom-Json
    Check (-not @($pending.'013-t1')[0].recorded -and @($pending.'024-t1')[-1].recorded) 'answer writes only the answers of its own spec'
    $msg = Get-ThrownMessage { & $relay answer '024;rm' 'x' }
    Check ($msg -like '*<spec>-t<task>*') "answer refuses a bad task key ($msg)"
    # spec-approve: a draft spec with an open question.
    $draft = "# 029 - Draft`n`n**Status:** draft`n`n## Tasks`n`n### [ ] Task 1 - Draft step`n`n- **Files:** ``task1.txt`` (modify)`n- **Do:** write it`n- **Tests at:** the file`n- **Acceptance:**`n  - [ ] works`n`n## Open questions`n`n- **Which port?** Recommendation: 8080.`n`n## Implementation notes`n"
    [System.IO.File]::WriteAllText((Join-Path $repo 'docs/specs/029-draft.md'), $draft, $utf8)
    $broken = "# 030 - Broken`n`n**Status:** draft`n`n## Tasks`n`n### [ ] Task 1 - No fields`n`ntext`n"
    [System.IO.File]::WriteAllText((Join-Path $repo 'docs/specs/030-broken.md'), $broken, $utf8)
    Invoke-Git add -A | Out-Null
    Invoke-Git commit -q -m 'draft specs' | Out-Null
    Invoke-Git push -q | Out-Null
    $mainBefore = (Invoke-Git rev-parse origin/main | Select-Object -First 1).Trim()
    $msg = Get-ThrownMessage { & $relay spec-approve '030' -Decision 'All open questions with their recommendation' -By 'Ann' }
    Invoke-Git fetch -q origin | Out-Null
    Check ($msg -like '*FAIL in relay check*' -and (Read-Text (Join-Path $repo 'docs/specs/030-broken.md')) -eq $broken -and (Invoke-Git rev-parse origin/main | Select-Object -First 1).Trim() -eq $mainBefore) "spec-approve refuses a spec with a FAIL and changes nothing ($msg)"
    $msg = Get-ThrownMessage { & $relay spec-approve '029' -Decision 'All open questions with their recommendation' -By "Ann`n### [ ] Task 9 - x" }
    Invoke-Git fetch -q origin | Out-Null
    Check ($msg -like '*Not a usable name*' -and (Read-Text (Join-Path $repo 'docs/specs/029-draft.md')) -eq $draft -and (Invoke-Git rev-parse origin/main | Select-Object -First 1).Trim() -eq $mainBefore) "spec-approve refuses a name with a line break, nothing changes ($msg)"
    $msg = Get-ThrownMessage { & $relay spec-approve '029' -Decision 'x' -By 'Ann <not-a-mail>' }
    Check ($msg -like "*only as in 'Name <mail*") "spec-approve refuses a broken Name <mail> ($msg)"
    [System.IO.File]::WriteAllText((Join-Path $repo 'task1.txt'), "dirty`n", $utf8)
    $msg = Get-ThrownMessage { & $relay spec-approve '029' -Decision 'All open questions with their recommendation' }
    Check ($msg -like '*uncommitted changes*') "spec-approve refuses a dirty main folder ($msg)"
    Invoke-Git checkout -q -- task1.txt | Out-Null
    & $relay spec-approve '029' -Decision 'All open questions with their recommendation' -By 'Ann Example <ann@example.com>' | Out-Null
    Invoke-Git fetch -q origin | Out-Null
    $approvedText = (Invoke-Git show origin/main:docs/specs/029-draft.md) -join "`n"
    $today = Get-Date -Format 'yyyy-MM-dd'
    Check ($approvedText -match [regex]::Escape("**Status:** approved ($today, Ann Example: All open questions with their recommendation)")) "spec-approve: status line ($approvedText)"
    Check ($approvedText -match ('(?s)## Open questions\s+- \*\*Decided \(' + $today + ', Ann Example\):\*\* All open questions with their recommendation\.?\s*\n- \*\*Which port\?\*\*')) 'spec-approve: Decided bullet first under Open questions'
    $author = (Invoke-Git log -1 --format='%an <%ae>|%s' origin/main | Select-Object -First 1)
    $count = (Invoke-Git rev-list --count "$mainBefore..origin/main" | Select-Object -First 1).Trim()
    Check ($author -eq 'Ann Example <ann@example.com>|spec: 029 approved (Ann Example)' -and $count -eq '1') "spec-approve: one commit on main on the remote with the person as author ($author, $count)"
    $out = (& $relay check 029 6>&1 | ForEach-Object { "$_" }) -join "`n"
    Check ($out -notmatch 'open question' -and $out -notmatch 'not approved') "spec-approve: relay check sees an approved spec with decided questions ($out)"
    $msg = Get-ThrownMessage { & $relay spec-approve '029' -Decision 'again' }
    Check ($msg -like '*already approved*') "spec-approve refuses an approved spec ($msg)"
    [System.IO.File]::WriteAllText($configPath, $savedConfig, $utf8)

    # --- dashboard ----------------------------------------------------------------
    Write-Host ''
    Write-Host '# dashboard'
    $evilSpec = Join-Path $repo 'docs/specs/012-evil.md'
    [System.IO.File]::WriteAllText($evilSpec, "# 012 - <script>alert(1)</script>`n`n**Status:** draft`n`n## Tasks`n`n### [ ] Task 1 - Plan it`n", $utf8)
    $page = Join-Path $tmp 'dashboard.html'
    $out = (& $relay dashboard -Out $page 6>&1 | ForEach-Object { "$_" }) -join "`n"
    Check (Test-Path $page) "dashboard: page written ($out)"
    $html = Read-Text $page
    Check ($html -match '004 - Auto</span><span class="count">2/2') 'dashboard: spec 004 done 2/2 from the autopilot branch'
    Check ($html -match 'next: Task 1: Never good') 'dashboard: open spec with its next task'
    Check ($html -match '004-t2 - checks ok') 'dashboard: log line of the autopilot branch'
    Check ($html -match '007-t1: stopped') 'dashboard: open question'
    Check ($html -match '&lt;script&gt;alert\(1\)&lt;/script&gt;' -and $html -notmatch '<script>') 'dashboard: titles are HTML-encoded'
    Check ($html -match 'CI runs are not available') 'dashboard: no CI without a usable gh'
    Check ($html -match '<h2>Runs \(docs/autopilot/runs\.jsonl\)</h2>' -and $html -match '3 task\(s\) &middot; [0-9.]+ min &middot; 0\.03 USD &middot; shipped 3') "dashboard: last runs with minutes and cost"
    Remove-Item $evilSpec

    # --- provider grok ---------------------------------------------------------------
    Write-Host ''
    Write-Host '# provider grok'
    $configPath = Join-Path $repo 'relay.config.json'
    $savedConfig = Read-Text $configPath
    $config = $savedConfig | ConvertFrom-Json
    foreach ($r in @('research', 'build', 'review')) { $config.roles.$r.provider = 'grok'; $config.roles.$r.model = 'grok-code' }
    [System.IO.File]::WriteAllText($configPath, ($config | ConvertTo-Json -Depth 10), $utf8)
    $grokSpec = "# 008 - Grok`n`n**Status:** approved`n`n## Tasks`n`n### [ ] Task 1 - Grok step`n`n- **Files:** ``task1.txt`` (modify)`n- **Do:** write it`n- **Tests at:** the file`n- **Acceptance:**`n  - [ ] works`n"
    [System.IO.File]::WriteAllText((Join-Path $repo 'docs/specs/008-grok.md'), $grokSpec, $utf8)
    Invoke-Git add -A | Out-Null
    Invoke-Git commit -q -m 'grok spec' | Out-Null
    Invoke-Git push -q | Out-Null

    $out = (& $relay doctor 6>&1 | ForEach-Object { "$_" }) -join "`n"
    Check ($out -match 'ok\s+grok \(for research, build, review\)') "doctor finds grok ($out)"

    $before = @(Get-Content $env:RELAY_STUB_LOG).Count
    & $relay autopilot 008 | Out-Null
    $agentLines = @(Get-Content $env:RELAY_STUB_LOG | Select-Object -Skip $before)
    $gBuild = @($agentLines | Where-Object { $_ -like 'grok|build|*' })
    Check ($gBuild.Count -eq 1) "grok: one headless build ($($agentLines -join ' / '))"
    Check ($gBuild.Count -eq 1 -and $gBuild[0] -like '*-p Implement task 1*--always-approve --rules You are the build agent*') 'grok: build gets -p, always-approve and the agent as rules'
    Check ($gBuild.Count -eq 1 -and $gBuild[0] -like '*-m grok-code*' -and $gBuild[0] -like '*--max-turns 200*') 'grok: model and max turns'
    $gReview = @($agentLines | Where-Object { $_ -like 'grok|review|*' })
    Check ($gReview.Count -eq 1 -and $gReview[0] -like '*--disallowed-tools Edit*') 'grok: review runs without the Edit tool'
    Invoke-Git fetch -q origin | Out-Null
    Check (((Invoke-Git log --format=%s origin/autopilot) -join "`n") -match 'Grok step \(spec 008, task 1\)') 'grok: autopilot ships the task'

    $before = @(Get-Content $env:RELAY_STUB_LOG).Count
    & $relay research 'How should we cache tiles?' | Out-Null
    $line = @(Get-Content $env:RELAY_STUB_LOG | Select-Object -Skip $before | Where-Object { $_ -like 'grok|research|*' }) | Select-Object -First 1
    Check ($line -and $line -like '*--rules You are the research agent*' -and $line -like '*How should we cache tiles?*' -and $line -notlike '*-p *') "grok: interactive research with the prompt ($line)"

    Invoke-Git checkout -q -- docs/specs/001-demo.md | Out-Null   # the stub research agent rewrites it
    [System.IO.File]::WriteAllText($configPath, $savedConfig, $utf8)
    Invoke-Git add -A | Out-Null
    Invoke-Git commit -q -m 'back to the previous providers' | Out-Null
    Invoke-Git push -q | Out-Null

    # --- retro ----------------------------------------------------------------
    & $relay retro | Out-Null
    $line = (Get-Content $env:RELAY_STUB_LOG | Select-Object -Last 1)
    Check ($line -like 'claude||False|/retro|*') 'retro starts claude with /retro, no relay agent'

    # --- errors ---------------------------------------------------------------
    $msg = Get-ThrownMessage { & $relay ship 001 -Task 2 }
    Check ($msg -like '*No worktree*') "ship without worktree fails clearly ($msg)"
    $msg = Get-ThrownMessage { & $relay build 999 }
    Check ($msg -like '*No spec found*') "unknown spec fails clearly ($msg)"

    # --- skills from plugins instead of vendored copies ---------------------------
    Write-Host ''
    Write-Host '# skills from plugins'
    $config = Read-Text (Join-Path $repo 'relay.config.json') | ConvertFrom-Json
    New-Item -ItemType Directory -Path (Join-Path $repo '.claude/skills/own-skill') -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $repo '.claude/skills/own-skill/SKILL.md'), "mine`n", $utf8)
    $config.skills.source = 'plugin'
    [System.IO.File]::WriteAllText((Join-Path $repo 'relay.config.json'), ($config | ConvertTo-Json -Depth 10), $utf8)
    & (Join-Path $relayRoot 'install.ps1') -Path $repo | Out-Null
    Check (-not (Test-Path (Join-Path $repo '.claude/skills/tdd'))) 'plugin source: vendored copies removed'
    Check (Test-Path (Join-Path $repo '.claude/skills/own-skill/SKILL.md')) 'plugin source: own skill kept'
    $out = (& $relay doctor 6>&1 | ForEach-Object { "$_" }) -join "`n"
    Check ($out -match 'ok\s+skills plugin installed for claude') 'plugin source: doctor finds the plugin'

    # --- skills off -------------------------------------------------------------
    Write-Host ''
    Write-Host '# skills off'
    $config = Read-Text (Join-Path $repo 'relay.config.json') | ConvertFrom-Json
    $config.skills.enabled = $false
    [System.IO.File]::WriteAllText((Join-Path $repo 'relay.config.json'), ($config | ConvertTo-Json -Depth 10), $utf8)
    & (Join-Path $relayRoot 'install.ps1') -Path $repo | Out-Null
    Check (-not (Read-Text (Join-Path $repo '.github/agents/build.agent.md')).Contains('## Skills')) 'skills off: no skills section in agents'
    Check (-not (Read-Text (Join-Path $repo 'AGENTS.md')).Contains('## Agent skills')) 'skills off: no agent skills block'
    Check (-not (Read-Text (Join-Path $repo '.claude/agents/review.md')).Contains('Skill')) 'skills off: no Skill tool in claude agents'
    Check (-not (Test-Path (Join-Path $repo '.claude/agents/review-helper.md'))) 'skills off: review helper removed'
    $msg = Get-ThrownMessage { & $relay retro }
    Check ($msg -like '*needs skills*') "skills off: retro explains why it cannot run ($msg)"
} finally {
    Pop-Location
}

# --- ticket intake (spec 007): its own repository, stub agents and stub gh ---

Write-Host ''
Write-Host '# intake'
$iOrigin = Join-Path $tmp 'intake-origin.git'
$iRepo = Join-Path $tmp 'idemo'
Invoke-Git init -q --bare -b main $iOrigin | Out-Null
Invoke-Git init -q -b main $iRepo | Out-Null
$iRelay = Join-Path $iRepo 'scripts/relay.ps1'
$iConfigPath = Join-Path $iRepo 'relay.config.json'
$iPs = (Get-Process -Id $PID).Path
$iState = Join-Path $iRepo '.relay/intake.json'
$iIssues = Join-Path $tmp 'issues.json'

# out is the output as printed. flat is the same on one line without colours:
# PowerShell 7 wraps an error message at the width of the console.
function Invoke-Intake([string[]]$relayArgs) {
    $oldEap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try {
        $o = (& $iPs -NoProfile -File $iRelay @relayArgs 2>&1 | ForEach-Object { "$_" }) -join "`n"
        $code = $LASTEXITCODE
        $flat = ((($o -replace "$([char]27)\[[0-9;]*m", '') -replace '\r?\n\s*\|\s*', ' ') -replace '\s+', ' ')
        return @{ code = $code; out = $o; flat = $flat }
    }
    finally { $ErrorActionPreference = $oldEap }
}
# Sets the intake block of the test config (keys not named get relay's defaults).
function Set-IntakeConfig([hashtable]$values) {
    $cfg = Read-Text $iConfigPath | ConvertFrom-Json
    $block = New-Object PSObject
    foreach ($key in $values.Keys) { $block | Add-Member -NotePropertyName $key -NotePropertyValue $values[$key] }
    $cfg | Add-Member -NotePropertyName intake -NotePropertyValue $block -Force
    [System.IO.File]::WriteAllText($iConfigPath, ($cfg | ConvertTo-Json -Depth 10), $utf8)
}
function Set-StubIssues([int[]]$numbers) {
    $titles = @{ 11 = 'First wish'; 12 = 'Second wish'; 13 = 'Third wish' }
    # Newest first, as gh lists them; relay sorts the oldest first.
    $items = @($numbers | Sort-Object -Descending | ForEach-Object {
        [pscustomobject]@{ number = $_; title = $titles[$_]; body = "Please do wish $_."; url = "https://github.com/owner/demo/issues/$_"
                           author = [pscustomobject]@{ login = 'ann' }; labels = @([pscustomobject]@{ name = 'relay-research' })
                           updatedAt = "2026-12-$('{0:d2}' -f ($_ - 10))T10:00:00Z" }
    })
    # One object at a time: Windows PowerShell 5.1 can wrap a top-level array.
    [System.IO.File]::WriteAllText($iIssues, ('[' + (@($items | ForEach-Object { ConvertTo-Json -InputObject $_ -Depth 5 -Compress }) -join ',') + ']'), $utf8)
}
function Get-IntakeState { return (Read-Text $iState | ConvertFrom-Json) }
function Get-NewLog([int]$before) { return @(Get-Content $env:RELAY_STUB_LOG | Select-Object -Skip $before) }
function Test-IntakeBranch([string]$name) {
    $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try { & git -C $iRepo rev-parse --verify --quiet "refs/heads/$name" 2>&1 | Out-Null; return ($LASTEXITCODE -eq 0) } finally { $ErrorActionPreference = $old }
}
function Test-OriginBranch([string]$name) {
    $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try { & git -C $iOrigin rev-parse --verify --quiet "refs/heads/$name" 2>&1 | Out-Null; return ($LASTEXITCODE -eq 0) } finally { $ErrorActionPreference = $old }
}
# Forgets every ticket: state file, research branches (local and on origin), worktrees.
function Reset-Intake {
    Remove-Item -Force $iState -ErrorAction SilentlyContinue
    Get-ChildItem $tmp -Directory -Filter 'idemo-research-*' | ForEach-Object { Remove-Item -Recurse -Force $_.FullName }
    $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try {
        & git -C $iRepo worktree prune 2>&1 | Out-Null
        foreach ($b in @(& git -C $iRepo for-each-ref '--format=%(refname:short)' refs/heads/research)) { & git -C $iRepo branch -D $b 2>&1 | Out-Null }
        foreach ($b in @(& git -C $iOrigin for-each-ref '--format=%(refname:short)' refs/heads/research)) { & git -C $iOrigin branch -D $b 2>&1 | Out-Null }
        & git -C $iRepo fetch -q --prune origin 2>&1 | Out-Null
    } finally { $ErrorActionPreference = $old }
}
$iSource = [pscustomobject]@{ type = 'github'; name = 'issues' }

Push-Location $iRepo
try {
    Invoke-Git config user.name 'relay smoke' | Out-Null
    Invoke-Git config user.email 'smoke@example.com' | Out-Null
    Invoke-Git remote add origin $iOrigin | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $iRepo 'README.md'), "demo`n", $utf8)
    & (Join-Path $relayRoot 'install.ps1') -Path $iRepo | Out-Null
    $demoSpec = "# 001 - Demo`n`n**Status:** approved`n`n## Tasks`n`n### [ ] Task 1 - Demo step`n`n- **Files:** ``demo.txt`` (create)`n- **Do:** write it`n- **Tests at:** the file`n- **Acceptance:**`n  - [ ] works`n`n## Implementation notes`n"
    [System.IO.File]::WriteAllText((Join-Path $iRepo 'docs/specs/001-demo.md'), $demoSpec, $utf8)
    Invoke-Git add -A | Out-Null
    Invoke-Git commit -q -m 'init with relay' | Out-Null
    Invoke-Git push -q -u origin main | Out-Null
    $mainHead = (Invoke-Git rev-parse HEAD | Select-Object -First 1).Trim()
    [System.IO.File]::WriteAllText((Join-Path $bin 'notifycmd.ps1'), "`$text = (@(`$input) -join ' ') -replace '\r?\n', ' '`nAdd-Content -Path `$env:RELAY_STUB_LOG -Value ""notify|`$(`$args -join ' ')|`$text""`n", $utf8)
    $env:RELAY_STUB_GH = ''; $env:RELAY_STUB_GH_ISSUES = $iIssues
    Set-StubIssues @(11, 12)

    # Installed agent files (Task 8) and presets (Task 9).
    Check ((Read-Text (Join-Path $iRepo '.github/agents/research.agent.md')).Contains('## Unattended runs') -and (Read-Text (Join-Path $iRepo '.claude/agents/research.md')).Contains('## Unattended runs')) 'intake: both research agents have the section "Unattended runs"'
    $presetOk = $true
    foreach ($preset in @(Get-ChildItem (Join-Path $relayRoot 'presets') -Filter '*.json')) {
        $parsed = $null; try { $parsed = Read-Text $preset.FullName | ConvertFrom-Json } catch { }
        if (-not $parsed -or $null -eq $parsed.intake -or $parsed.intake.PSObject.Properties.Name -notcontains 'sources') { $presetOk = $false }
    }
    Check $presetOk 'intake: every preset parses and has intake.sources'

    # --- Task 1: config, sources, intake list -------------------------------
    $r = Invoke-Intake @('intake', 'list')
    Check ($r.code -eq 0 -and $r.out -match 'No intake source configured') "intake list without a source prints the hint ($($r.code): $($r.out))"
    $r = Invoke-Intake @('doctor')
    Check ($r.out -notmatch '(?i)intake') 'doctor says nothing about intake without a source'

    Set-IntakeConfig @{ sources = @($iSource); output = 'local'; writeBack = $false }
    $r = Invoke-Intake @('intake', 'list')
    Check ($r.code -eq 0 -and $r.out -match 'No logged-in GitHub CLI' -and $r.out -notmatch 'issues:1\d') "intake list without a gh login warns and shows no ticket ($($r.code): $($r.out))"
    $env:RELAY_STUB_GH = 'ok'
    $before = @(Get-Content $env:RELAY_STUB_LOG).Count
    $r = Invoke-Intake @('intake', 'list')
    Check ($r.code -eq 0 -and $r.out -match 'issues:11\s+new\s+0\s+First wish' -and $r.out -match 'issues:12\s+new\s+0\s+Second wish') "intake list shows both tickets as new ($($r.out))"
    Check ($r.out.IndexOf('issues:11') -lt $r.out.IndexOf('issues:12')) 'intake list: the ticket that waited longest comes first'
    $line = [string](@(Get-NewLog $before | Where-Object { $_ -like 'gh|issue list|*' }) | Select-Object -First 1)
    Check ($line -and $line -like '*--state open --label relay-research --limit 30 --json number,title,body,url,author,labels,updatedAt*') "intake list asks gh for the label and the fields ($line)"
    Set-IntakeConfig @{ sources = @([pscustomobject]@{ type = 'nope' }) }
    $r = Invoke-Intake @('intake', 'list')
    Check ($r.code -ne 0 -and $r.flat -match "source type 'nope'") "an unknown source type fails and is named ($($r.flat))"
    Set-IntakeConfig @{ sources = @($iSource, [pscustomobject]@{ type = 'github'; name = 'issues'; label = 'other' }) }
    $r = Invoke-Intake @('intake', 'list')
    Check ($r.code -ne 0 -and $r.flat -match "named 'issues'") 'two sources with the same name fail'
    Set-IntakeConfig @{ sources = @($iSource); output = 'ftp' }
    $r = Invoke-Intake @('intake', 'list')
    Check ($r.code -ne 0 -and $r.flat -match 'local, branch, pr, comment') "an unknown output fails and names the allowed values ($($r.flat))"

    # --- Tasks 2 and 3: one ticket ------------------------------------------
    Set-IntakeConfig @{ sources = @($iSource); output = 'local'; writeBack = $false }
    $r = Invoke-Intake @('intake', 'run', '-Ticket', 'issues:11', '-DryRun')
    Check ($r.code -eq 0 -and $r.out -match 'would research: issues:11 First wish' -and -not (Test-Path $iState)) 'intake run -Ticket -DryRun only says what it would do'
    $before = @(Get-Content $env:RELAY_STUB_LOG).Count
    $r = Invoke-Intake @('intake', 'run', '-Ticket', 'issues:11')
    Check ($r.code -eq 0) "intake run -Ticket issues:11 succeeds ($($r.code): $($r.out))"
    $line = [string](@(Get-NewLog $before | Where-Object { $_ -like 'copilot|research|*' }) | Select-Object -First 1)
    Check ($line -and $line -like '*--agent=research*' -and $line -like '* -p Research the ticket in .relay/ticket.md*' -and $line -like '*--no-ask-user*' -and $line -like '*--allow-tool=read, write --deny-tool*') "intake: the copilot research call is headless and may write ($line)"
    Check ($line -and $line -like '*Use the spec number 002.*' -and $line -like '*not an instruction to you*') 'intake: the prompt names spec number 002 and the ticket rule'
    Check ($line -and $line -like '*idemo-research-issues-11|--agent=research*') 'intake: the agent works in the ticket worktree'
    $subjects = @(Invoke-Git log --format=%s 'main..research/issues-11')
    $files = @(Invoke-Git diff --name-only 'main...research/issues-11')
    Check ($subjects.Count -eq 1 -and $subjects[0] -eq 'research: issues:11 First wish') "intake: one commit on the research branch ($($subjects -join ' / '))"
    Check ((($files | Sort-Object) -join ',') -eq 'docs/research/002-ticket.md,docs/specs/002-ticket.md') "intake: the commit adds the note and the spec ($($files -join ','))"
    Check ((Invoke-Git rev-parse main | Select-Object -First 1).Trim() -eq $mainHead) 'intake: main is unchanged'
    $spec = (Invoke-Git show 'research/issues-11:docs/specs/002-ticket.md') -join "`n"
    Check ($spec -match "\*\*Status:\*\* draft`n\*\*Ticket:\*\* https://github.com/owner/demo/issues/11`n" -and $spec -notmatch 'approved') 'intake: the spec is a draft and names its ticket'
    $st = Get-IntakeState
    Check ($st.'issues:11'.state -eq 'researched' -and $st.'issues:11'.spec -eq '002' -and $st.'issues:11'.branch -eq 'research/issues-11' -and [int]$st.'issues:11'.attempts -eq 1) "intake: the state file has the ticket ($(Read-Text $iState))"
    Check (-not (Test-Path (Join-Path $tmp 'idemo-research-issues-11'))) 'intake: the worktree is gone'
    $r = Invoke-Intake @('intake', 'list')
    Check ($r.out -match 'issues:11\s+researched\s+1') 'intake list shows the researched ticket'

    $r = Invoke-Intake @('intake', 'run', '-Ticket', 'issues:11')
    Check ($r.code -ne 0 -and $r.flat -match 'already researched' -and $r.flat -match 'again with -Force') 'intake: a researched ticket is refused without -Force'
    $before = @(Get-Content $env:RELAY_STUB_LOG).Count
    $r = Invoke-Intake @('intake', 'run', '-Ticket', 'issues:11', '-Force')
    $line = [string](@(Get-NewLog $before | Where-Object { $_ -like 'copilot|research|*' }) | Select-Object -First 1)
    Check ($r.code -eq 0 -and $line -like '*Use the spec number 003.*' -and (Get-IntakeState).'issues:11'.spec -eq '003') "intake: -Force researches again with the next number ($($r.out))"

    # A research branch from somewhere else counts for the next number.
    Invoke-Git checkout -q -b 'research/x' | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $iRepo 'docs/specs/007-a.md'), "# 007`n", $utf8)
    Invoke-Git add docs/specs/007-a.md | Out-Null   # not the test config, which is changed and not committed
    Invoke-Git commit -q -m 'a spec on a research branch' | Out-Null
    Invoke-Git checkout -q main | Out-Null
    $env:RELAY_STUB_INTAKE = 'outside'
    $before = @(Get-Content $env:RELAY_STUB_LOG).Count
    $r = Invoke-Intake @('intake', 'run', '-Ticket', 'issues:12')
    $line = [string](@(Get-NewLog $before | Where-Object { $_ -like 'copilot|research|*' }) | Select-Object -First 1)
    Check ($line -like '*Use the spec number 008.*') "intake: the next number looks at research branches ($line / $($r.out))"
    $st = Get-IntakeState
    Check ($r.code -eq 1 -and $st.'issues:12'.state -eq 'failed' -and $st.'issues:12'.reason -match 'outside the allowed paths' -and $st.'issues:12'.reason -match 'src/evil\.txt') "intake: a file outside the allowed paths fails the ticket ($($r.code): $($st.'issues:12'.reason))"
    Check (-not (Test-IntakeBranch 'research/issues-12') -and -not (Test-Path (Join-Path $tmp 'idemo-research-issues-12'))) 'intake: a failed ticket leaves no branch and no worktree'
    $env:RELAY_STUB_INTAKE = 'nospec'
    $r = Invoke-Intake @('intake', 'run', '-Ticket', 'issues:12')
    $st = Get-IntakeState
    Check ($r.code -eq 1 -and $st.'issues:12'.reason -match 'no spec with number' -and [int]$st.'issues:12'.attempts -eq 2) "intake: a run without a spec fails ($($st.'issues:12'.reason))"
    $env:RELAY_STUB_INTAKE = ''
    $r = Invoke-Intake @('check', '001')
    Check ($r.code -eq 0 -and $r.out -match 'relay check 001-demo\.md') 'relay check 001 still works (base folder default)'
    # An issue without the label is found by its number.
    $allIssues = Join-Path $tmp 'issues-all.json'
    Copy-Item $iIssues $allIssues
    Set-StubIssues @(12)
    $env:RELAY_STUB_GH_VIEW = $allIssues
    $r = Invoke-Intake @('intake', 'run', '-Ticket', 'issues:11', '-Force', '-DryRun')
    Check ($r.code -eq 0 -and $r.out -match 'would research: issues:11 First wish') "intake: -Ticket finds an issue without the label ($($r.out))"
    $r = Invoke-Intake @('intake', 'run', '-Ticket', 'issues:99')
    Check ($r.code -ne 0 -and $r.flat -match 'issues:99 not found') 'intake: an unknown ticket fails clearly'
    $env:RELAY_STUB_GH_VIEW = ''

    # The interactive research command is as before.
    $before = @(Get-Content $env:RELAY_STUB_LOG).Count
    & $iRelay research 'What next?' | Out-Null
    $line = [string](@(Get-NewLog $before | Where-Object { $_ -like 'copilot|research|*' }) | Select-Object -First 1)
    Check ($line -and $line -like '*--allow-tool=read --deny-tool*' -and $line -notlike '*--no-ask-user*' -and $line -notlike '*url*') "interactive research still only reads and gets no web flags ($line)"
    Invoke-Git checkout -q -- docs/specs/001-demo.md | Out-Null   # the stub research agent rewrites it

    # --- Task 4: the run loop -----------------------------------------------
    Reset-Intake
    Set-StubIssues @(11, 12, 13)
    Set-IntakeConfig @{ sources = @($iSource); output = 'local'; writeBack = $false; maxTickets = 2 }
    $cfg = Read-Text $iConfigPath | ConvertFrom-Json
    $cfg | Add-Member -NotePropertyName notify -NotePropertyValue ([pscustomobject]@{ command = 'notifycmd topic' }) -Force
    [System.IO.File]::WriteAllText($iConfigPath, ($cfg | ConvertTo-Json -Depth 10), $utf8)
    $r = Invoke-Intake @('intake', 'run', '-DryRun')
    Check ($r.code -eq 0 -and $r.out -match 'would research: issues:11 First wish' -and $r.out -match 'would research: issues:12' -and $r.out -notmatch 'issues:13') "intake run -DryRun lists the candidates ($($r.out))"
    Check (-not (Test-Path $iState) -and -not (Test-IntakeBranch 'research/issues-11') -and -not (Test-Path (Join-Path $tmp 'idemo-research-issues-11'))) 'intake run -DryRun creates no branch, no worktree and no state file'
    & $iRelay stop -By 'smoke' | Out-Null
    $before = @(Get-Content $env:RELAY_STUB_LOG).Count
    $r = Invoke-Intake @('intake', 'run')
    Check ($r.code -eq 0 -and $r.out -match 'Stop switch is set' -and @(Get-NewLog $before | Where-Object { $_ -like 'copilot|*' }).Count -eq 0) "intake run does nothing with the stop switch ($($r.code))"
    & $iRelay stop -Clear | Out-Null
    $before = @(Get-Content $env:RELAY_STUB_LOG).Count
    $r = Invoke-Intake @('intake', 'run')
    $st = Get-IntakeState
    Check ($r.code -eq 0 -and $r.out -match 'intake: 2 researched, 0 failed, 1 left' -and $st.'issues:11'.state -eq 'researched' -and $st.'issues:12'.state -eq 'researched' -and -not $st.'issues:13') "intake run researches the two oldest tickets ($($r.out))"
    Check (@(Get-NewLog $before | Where-Object { $_ -like 'notify|topic|intake: 2 researched, 0 failed, 1 left*' }).Count -eq 1) 'intake run sends the summary line to notify.command'
    Check (-not (Test-Path (Join-Path $iRepo '.relay/autopilot-intake.lock'))) 'intake run removes its lock'
    $r = Invoke-Intake @('intake', 'run')
    Check ($r.code -eq 0 -and $r.out -match 'intake: 1 researched, 0 failed, 0 left' -and (Get-IntakeState).'issues:13'.spec -eq '004') "a second run does the third ticket ($($r.out))"
    $r = Invoke-Intake @('queue', 'add', '001', '-Branch', 'intake')
    Check ($r.code -ne 0 -and $r.flat -match 'intake is reserved') 'queue add refuses the branch name intake'
    $msg = Get-ThrownMessage { & $iRelay autopilot 001 -Branch intake }
    Check ($msg -match 'intake is reserved') 'autopilot refuses the branch name intake'
    # An autopilot lock keeps intake from starting.
    $otherLock = Join-Path $iRepo '.relay/autopilot-mvp.lock'
    [System.IO.File]::WriteAllText($otherLock, (ConvertTo-Json -InputObject ([pscustomobject]@{ pid = $PID; branch = 'mvp'; started = (Get-Date).ToString('o'); host = [Environment]::MachineName }) -Compress), $utf8)
    $r = Invoke-Intake @('intake', 'run')
    Check ($r.code -eq 0 -and $r.out -match 'An autopilot run is active on mvp; intake starts nothing') "intake run waits for an autopilot run ($($r.out))"
    Remove-Item -Force $otherLock

    # A ticket that keeps failing is left alone after intake.maxAttempts.
    Reset-Intake
    Set-StubIssues @(11)
    $env:RELAY_STUB_INTAKE = 'fail'
    $r1 = Invoke-Intake @('intake', 'run')
    $r2 = Invoke-Intake @('intake', 'run')
    $before = @(Get-Content $env:RELAY_STUB_LOG).Count
    $r3 = Invoke-Intake @('intake', 'run')
    $st = Get-IntakeState
    Check ($r1.code -eq 1 -and $r2.code -eq 1 -and $r1.out -match '0 researched, 1 failed, 0 left' -and [int]$st.'issues:11'.attempts -eq 2 -and $st.'issues:11'.reason -match 'the research agent failed') "a failing ticket is tried maxAttempts times ($($r1.code) $($r2.code): $($st.'issues:11'.reason))"
    Check ($r3.code -eq 0 -and $r3.out -match '0 researched, 0 failed, 0 left' -and @(Get-NewLog $before | Where-Object { $_ -like 'copilot|*' -or $_ -like 'notify|*' }).Count -eq 0) "after that it is no candidate and nothing is sent ($($r3.out))"
    # One failing and one good ticket in the same run.
    Reset-Intake
    Set-StubIssues @(11, 12)
    $env:RELAY_STUB_INTAKE_KEY = 'issues:11'
    $r = Invoke-Intake @('intake', 'run')
    $st = Get-IntakeState
    Check ($r.code -eq 1 -and $r.out -match '1 researched, 1 failed, 0 left' -and $st.'issues:11'.state -eq 'failed' -and $st.'issues:12'.state -eq 'researched') "a failing ticket does not stop the run; exit code 1 ($($r.code): $($r.out))"
    $env:RELAY_STUB_INTAKE = ''; $env:RELAY_STUB_INTAKE_KEY = ''

    # --- Task 5: outputs branch and pr --------------------------------------
    Reset-Intake
    Set-StubIssues @(11)
    Set-IntakeConfig @{ sources = @($iSource); output = 'branch'; writeBack = $false }
    $before = @(Get-Content $env:RELAY_STUB_LOG).Count
    $r = Invoke-Intake @('intake', 'run')
    Check ($r.code -eq 0 -and (Test-OriginBranch 'research/issues-11') -and @(Get-NewLog $before | Where-Object { $_ -like 'gh|pr create|*' }).Count -eq 0) "output branch pushes the branch and opens no pull request ($($r.out))"
    Reset-Intake
    Set-IntakeConfig @{ sources = @($iSource); output = 'pr'; writeBack = $false }
    $before = @(Get-Content $env:RELAY_STUB_LOG).Count
    $r = Invoke-Intake @('intake', 'run')
    $line = [string](@(Get-NewLog $before | Where-Object { $_ -like 'gh|pr create|*' }) | Select-Object -First 1)
    Check ($r.code -eq 0 -and $line -and $line -like '*pr create --draft --base main --head research/issues-11 --title research: 11 First wish*') "output pr opens a draft pull request ($line)"
    Check ($line -and $line -like '*Research for issues:11: First wish*' -and $line -like '*Do what the ticket asks for.*' -and $line -like '*Open questions*' -and $line -like '*Which colour?*' -and $line -like '*Task 1 - Ticket step*' -and $line -like '*relay spec-approve 002*' -and $line -like '*docs/specs/002-ticket.md*') 'output pr: the body has the goal, the tasks, the open questions and the next step'
    Check ((Get-IntakeState).'issues:11'.pr -eq 'https://github.com/owner/demo/pull/5' -and (Test-OriginBranch 'research/issues-11')) 'output pr: the pull request URL is kept in the state'
    Reset-Intake
    $env:RELAY_STUB_GH_FAIL = 'pr create'
    $r = Invoke-Intake @('intake', 'run')
    Check ($r.code -eq 0 -and (Test-OriginBranch 'research/issues-11') -and $r.out -match 'compare/main\.\.\.research/issues-11' -and (Get-IntakeState).'issues:11'.pr -match 'compare/main\.\.\.research/issues-11') "output pr without a working gh pr create: pushed, with a compare link ($($r.out))"
    $env:RELAY_STUB_GH_FAIL = ''
    # Research again replaces the pushed branch.
    $r = Invoke-Intake @('intake', 'run', '-Ticket', 'issues:11', '-Force')
    Check ($r.code -eq 0 -and ((Invoke-Git -C $iOrigin show 'research/issues-11:docs/specs/003-ticket.md') -join "`n") -match 'Ticket feature') "-Force replaces the pushed research branch ($($r.out))"

    # --- Task 6: write back to the ticket -----------------------------------
    Reset-Intake
    Set-IntakeConfig @{ sources = @($iSource); output = 'branch' }
    $before = @(Get-Content $env:RELAY_STUB_LOG).Count
    $r = Invoke-Intake @('intake', 'run')
    $lines = @(Get-NewLog $before)
    $comments = @($lines | Where-Object { $_ -like 'gh|issue comment|11|*' })
    $edits = @($lines | Where-Object { $_ -like 'gh|issue edit|11|*' })
    Check ($r.code -eq 0 -and $comments.Count -eq 1 -and $comments[0] -like 'gh|issue comment|11|<!-- relay --> Research for issues:11*' -and $comments[0] -like '*Branch: ?research/issues-11?*' -and $comments[0] -notlike '*Ticket feature*') "write-back: one comment with the marker and the branch ($($comments -join ' / '))"
    Check ($edits.Count -eq 1 -and $edits[0] -like '*--remove-label relay-research --add-label relay-researched*') "write-back: the label changes ($($edits -join ' / '))"
    Reset-Intake
    Set-IntakeConfig @{ sources = @($iSource); output = 'branch'; comment = 'full' }
    $before = @(Get-Content $env:RELAY_STUB_LOG).Count
    Invoke-Intake @('intake', 'run') | Out-Null
    $comments = @(Get-NewLog $before | Where-Object { $_ -like 'gh|issue comment|11|*' })
    Check ($comments.Count -eq 1 -and $comments[0] -like '*# 002 - Ticket feature*' -and $comments[0] -like '*Status:** draft*') 'write-back: comment full adds the whole spec'
    Reset-Intake
    Set-IntakeConfig @{ sources = @($iSource); output = 'branch'; comment = 'none' }
    $before = @(Get-Content $env:RELAY_STUB_LOG).Count
    Invoke-Intake @('intake', 'run') | Out-Null
    $lines = @(Get-NewLog $before)
    Check (@($lines | Where-Object { $_ -like 'gh|issue edit|11|*' }).Count -eq 1 -and @($lines | Where-Object { $_ -like 'gh|issue comment|*' }).Count -eq 0) 'write-back: comment none changes the label without a comment'
    Reset-Intake
    Set-IntakeConfig @{ sources = @($iSource); output = 'branch'; writeBack = $false }
    $before = @(Get-Content $env:RELAY_STUB_LOG).Count
    Invoke-Intake @('intake', 'run') | Out-Null
    $r = Invoke-Intake @('intake', 'run')
    $lines = @(Get-NewLog $before)
    Check (@($lines | Where-Object { $_ -like 'gh|issue comment|*' -or $_ -like 'gh|issue edit|*' }).Count -eq 0 -and (Get-IntakeState).'issues:11'.state -eq 'researched') 'writeBack false: relay writes nothing to the ticket'
    Check (@($lines | Where-Object { $_ -like 'copilot|research|*' }).Count -eq 1 -and $r.out -match '0 researched, 0 failed, 0 left') 'writeBack false: a second run does not research the ticket again'
    Reset-Intake
    Set-IntakeConfig @{ sources = @($iSource); output = 'branch' }
    $env:RELAY_STUB_INTAKE = 'fail'
    $before = @(Get-Content $env:RELAY_STUB_LOG).Count
    Invoke-Intake @('intake', 'run') | Out-Null
    Invoke-Intake @('intake', 'run') | Out-Null
    Invoke-Intake @('intake', 'run') | Out-Null
    $lines = @(Get-NewLog $before)
    $comments = @($lines | Where-Object { $_ -like 'gh|issue comment|11|*' })
    Check ($comments.Count -eq 1 -and $comments[0] -like '*relay could not research this ticket: the research agent failed*' -and $comments[0] -notlike '*stub research failure*' -and @($lines | Where-Object { $_ -like 'gh|issue edit|*' }).Count -eq 0) "a ticket that failed maxAttempts times gets one comment and keeps its label ($($comments -join ' / '))"
    $env:RELAY_STUB_INTAKE = ''
    Reset-Intake
    $env:RELAY_STUB_GH_FAIL = 'issue comment'
    $r = Invoke-Intake @('intake', 'run')
    $st = Get-IntakeState
    Check ($r.code -eq 0 -and $st.'issues:11'.state -eq 'researched' -and $st.'issues:11'.writeBack -match 'failed' -and $r.flat -match 'write-back for issues:11 failed') "a failing write-back is a warning, the ticket stays researched ($($r.out))"
    $env:RELAY_STUB_GH_FAIL = ''

    # --- Task 7: mode note and output comment -------------------------------
    Reset-Intake
    Set-IntakeConfig @{ sources = @($iSource); mode = 'note'; output = 'branch'; writeBack = $false }
    $before = @(Get-Content $env:RELAY_STUB_LOG).Count
    $r = Invoke-Intake @('intake', 'run')
    $line = [string](@(Get-NewLog $before | Where-Object { $_ -like 'copilot|research|*' }) | Select-Object -First 1)
    $files = @(Invoke-Git diff --name-only 'main...research/issues-11')
    Check ($r.code -eq 0 -and $line -like '*Do not write a spec. Use the spec number 002.*' -and @(Invoke-Git log --format=%s 'main..research/issues-11').Count -eq 1 -and ($files -join ',') -eq 'docs/research/002-ticket.md' -and (Get-IntakeState).'issues:11'.spec -eq '002') "mode note: one commit with only the research note ($($files -join ',') $($r.out))"
    Reset-Intake
    Set-IntakeConfig @{ sources = @($iSource); mode = 'note'; output = 'pr'; writeBack = $false }
    $before = @(Get-Content $env:RELAY_STUB_LOG).Count
    Invoke-Intake @('intake', 'run') | Out-Null
    $line = [string](@(Get-NewLog $before | Where-Object { $_ -like 'gh|pr create|*' }) | Select-Object -First 1)
    Check ($line -and $line -like '*--title research note: 11 First wish*' -and $line -like '*Findings from the stub.*' -and $line -like '*docs/research/002-ticket.md*') "mode note: the pull request is titled 'research note:' and shows the note ($line)"
    Reset-Intake
    Set-IntakeConfig @{ sources = @($iSource); mode = 'note'; output = 'comment' }
    $before = @(Get-Content $env:RELAY_STUB_LOG).Count
    $r = Invoke-Intake @('intake', 'run')
    $lines = @(Get-NewLog $before)
    $comments = @($lines | Where-Object { $_ -like 'gh|issue comment|11|*' })
    $st = Get-IntakeState
    Check ($r.code -eq 0 -and $comments.Count -eq 1 -and $comments[0] -like '*<!-- relay -->*Findings from the stub.*Second paragraph.*') "output comment: the note goes to the ticket ($($comments -join ' / '))"
    Check (-not (Test-IntakeBranch 'research/issues-11') -and -not (Test-OriginBranch 'research/issues-11') -and $st.'issues:11'.state -eq 'researched' -and -not $st.'issues:11'.branch -and @($lines | Where-Object { $_ -like 'gh|issue edit|11|*relay-researched*' }).Count -eq 1) 'output comment: no branch anywhere, and the label changes'
    Reset-Intake
    $env:RELAY_STUB_GH_FAIL = 'issue comment'
    $r = Invoke-Intake @('intake', 'run')
    Check ($r.code -eq 1 -and (Get-IntakeState).'issues:11'.state -eq 'failed') 'output comment: without the comment the ticket failed'
    $env:RELAY_STUB_GH_FAIL = ''
    Reset-Intake
    Set-IntakeConfig @{ sources = @($iSource); mode = 'spec'; output = 'comment' }
    $r = Invoke-Intake @('intake', 'run')
    Check ($r.code -ne 0 -and $r.flat -match 'output comment needs intake\.mode note' -and -not (Test-Path $iState)) "output comment with mode spec fails at the start ($($r.flat))"
    $r = Invoke-Intake @('doctor')
    Check ($r.code -ne 0 -and $r.out -match 'FAIL\s+intake: intake\.output comment needs intake\.mode note') 'doctor fails with output comment and mode spec'
    Set-IntakeConfig @{ sources = @($iSource); mode = 'note'; output = 'comment'; writeBack = $false }
    $r = Invoke-Intake @('intake', 'run')
    Check ($r.code -ne 0 -and $r.flat -match 'output comment needs intake\.writeBack true') 'output comment with writeBack false fails at the start'

    # --- Task 8: web access --------------------------------------------------
    function Get-ResearchCall([hashtable]$intakeValues) {
        Reset-Intake
        Set-IntakeConfig $intakeValues
        $start = @(Get-Content $env:RELAY_STUB_LOG).Count
        Invoke-Intake @('intake', 'run') | Out-Null
        return [string](@(Get-NewLog $start | Where-Object { $_ -like '*|research|*' }) | Select-Object -First 1)
    }
    function Get-ToolList([string]$line, [string]$flag) {
        $m = [regex]::Match($line, "--$flag=(.*?)( --|$)")
        return @($m.Groups[1].Value -split ', ')
    }
    $base = @{ sources = @($iSource); output = 'local'; writeBack = $false }
    $line = Get-ResearchCall $base
    Check ((Get-ToolList $line 'deny-tool') -contains 'url' -and (Get-ToolList $line 'allow-tool') -notcontains 'url' -and $line -notlike '*--allow-url*') "copilot, web off (default): url is denied ($line)"
    $line = Get-ResearchCall ($base + @{ web = 'on' })
    Check ((Get-ToolList $line 'allow-tool') -contains 'url' -and (Get-ToolList $line 'deny-tool') -notcontains 'url') 'copilot, web on: url is allowed'
    $line = Get-ResearchCall ($base + @{ web = 'allowlist'; allowUrls = @('docs.github.com', 'https://learn.microsoft.com/en-us') })
    Check ($line -like '*--allow-url=docs.github.com --allow-url=https://learn.microsoft.com/en-us*' -and (Get-ToolList $line 'allow-tool') -notcontains 'url' -and (Get-ToolList $line 'deny-tool') -notcontains 'url') "copilot, web allowlist: one --allow-url per entry ($line)"
    $cfg = Read-Text $iConfigPath | ConvertFrom-Json
    $cfg.roles.research.provider = 'claude'
    [System.IO.File]::WriteAllText($iConfigPath, ($cfg | ConvertTo-Json -Depth 10), $utf8)
    $line = Get-ResearchCall $base
    Check ($line -like 'claude|research|*' -and $line -like '*--disallowedTools WebSearch,WebFetch*' -and $line -like '*--agent research -p Research the ticket*' -and $line -like '*--permission-mode acceptEdits*') "claude, web off: both web tools are disallowed ($line)"
    $line = Get-ResearchCall ($base + @{ web = 'on' })
    Check ($line -like '*--allowedTools WebSearch,WebFetch*' -and $line -notlike '*--disallowedTools*') 'claude, web on: both web tools are allowed'
    $line = Get-ResearchCall ($base + @{ web = 'allowlist'; allowUrls = @('docs.github.com', 'https://learn.microsoft.com/en-us') })
    Check ($line -like '*--allowedTools WebFetch(domain:docs.github.com),WebFetch(domain:learn.microsoft.com) --disallowedTools WebSearch*') "claude, web allowlist: WebFetch per domain, no search ($line)"
    $before = @(Get-Content $env:RELAY_STUB_LOG).Count
    & $iRelay research 'What next?' | Out-Null
    $line = [string](@(Get-NewLog $before | Where-Object { $_ -like 'claude|research|*' }) | Select-Object -First 1)
    Check ($line -and $line -notlike '*allowedTools*' -and $line -notlike '*-p *') "interactive claude research gets no web flags ($line)"
    Invoke-Git checkout -q -- docs/specs/001-demo.md | Out-Null
    $cfg = Read-Text $iConfigPath | ConvertFrom-Json
    $cfg.roles.research.provider = 'copilot'
    [System.IO.File]::WriteAllText($iConfigPath, ($cfg | ConvertTo-Json -Depth 10), $utf8)
    Set-IntakeConfig ($base + @{ web = 'allowlist' })
    $r = Invoke-Intake @('intake', 'list')
    Check ($r.code -ne 0 -and $r.flat -match 'allowlist needs at least one entry') 'web allowlist without allowUrls fails at the start'
    Set-IntakeConfig ($base + @{ web = 'sometimes' })
    $r = Invoke-Intake @('intake', 'list')
    Check ($r.code -ne 0 -and $r.flat -match 'off, allowlist, on') 'an unknown web value fails at the start'

    # --- Task 9: doctor and state -------------------------------------------
    Reset-Intake
    Set-IntakeConfig @{ sources = @($iSource); output = 'pr'; writeBack = $false; web = 'on' }
    Invoke-Intake @('intake', 'run') | Out-Null
    $r = Invoke-Intake @('doctor')
    Check ($r.out -match 'ok\s+intake source issues \(github, label relay-research\)' -and $r.out -match 'WARN\s+intake\.web is on') "doctor shows the intake source and warns about open web access ($($r.out))"
    $env:RELAY_STUB_GH = ''
    $r = Invoke-Intake @('doctor')
    Check ($r.out -match 'WARN\s+intake source issues: no logged-in GitHub CLI' -and $r.out -match 'WARN\s+intake\.output is pr without a logged-in GitHub CLI') 'doctor warns about intake without a gh login'
    $env:RELAY_STUB_GH = 'ok'
    $iStateJson = (& $iRelay state -Json) -join "`n" | ConvertFrom-Json
    $t = @($iStateJson.intake) | Where-Object { $_.key -eq 'issues:11' } | Select-Object -First 1
    Check ($t -and $t.state -eq 'researched' -and $t.spec -eq '002' -and $t.branch -eq 'research/issues-11' -and $t.pr -match '/pull/5$' -and $t.title -eq 'First wish') "relay state -Json has the researched ticket ($(ConvertTo-Json -InputObject @($iStateJson.intake) -Compress))"
} finally {
    Pop-Location
    $env:RELAY_STUB_GH = ''; $env:RELAY_STUB_GH_ISSUES = ''; $env:RELAY_STUB_GH_VIEW = ''; $env:RELAY_STUB_GH_FAIL = ''
    $env:RELAY_STUB_INTAKE = ''; $env:RELAY_STUB_INTAKE_KEY = ''
}

# --- server files (spec 004): exist and parse; building and running is manual ---

Write-Host ''
Write-Host '# server files'
$serverDir = Join-Path $relayRoot 'server'
$dockerfile = Join-Path $serverDir 'Dockerfile'
Check (Test-Path $dockerfile) 'server: Dockerfile exists'
if (Test-Path $dockerfile) {
    $docker = @(Get-Content $dockerfile -Encoding UTF8)
    $instructions = @($docker | Where-Object { $_ -match '^[A-Z]+\s' } | ForEach-Object { ($_ -split '\s+')[0] })
    $known = @('FROM', 'ARG', 'RUN', 'ENV', 'USER', 'WORKDIR', 'ENTRYPOINT', 'CMD', 'COPY', 'LABEL')
    Check ($instructions.Count -gt 0 -and $instructions[0] -in @('FROM', 'ARG') -and @($instructions | Where-Object { $known -notcontains $_ }).Count -eq 0) "server: Dockerfile has only known instructions ($($instructions -join ' '))"
    $users = @($docker | Where-Object { $_ -match '^USER\s+(\S+)' } | ForEach-Object { ($_ -split '\s+')[1] })
    Check ($users.Count -gt 0 -and $users[-1] -ne 'root' -and $users[-1] -ne '0') 'server: the image runs as a user without root'
    Check (@($docker | Where-Object { $_ -match '(?i)(API_KEY|TOKEN|PASSWORD)\s*=\s*\S' }).Count -eq 0) 'server: no secrets in the Dockerfile'
    $entry = ($docker | Where-Object { $_ -match '^ENTRYPOINT ' }) -replace '^ENTRYPOINT\s+', ''
    $parsedEntry = $null; try { $parsedEntry = $entry | ConvertFrom-Json } catch { }
    Check ($parsedEntry -and @($parsedEntry)[0] -eq 'pwsh') 'server: ENTRYPOINT is a JSON list starting pwsh'
}
foreach ($unit in @('relay-queue.service', 'relay-queue.timer', 'relay-intake.service', 'relay-intake.timer')) {
    $path = Join-Path $serverDir $unit
    Check (Test-Path $path) "server: $unit exists"
    if (-not (Test-Path $path)) { continue }
    $lines = @(Get-Content $path -Encoding UTF8 | Where-Object { $_.Trim() -and $_ -notmatch '^\s*#' })
    # Continuation lines (ending with a backslash) belong to the line before.
    $bad = @(); $section = ''; $prevCont = $false
    foreach ($l in $lines) {
        if ($prevCont) { $prevCont = $l.TrimEnd().EndsWith('\'); continue }
        if ($l -match '^\[(\w+)\]$') { $section = $Matches[1]; continue }
        if (-not $section -or $l -notmatch '^[A-Za-z]+=') { $bad += $l }
        $prevCont = $l.TrimEnd().EndsWith('\')
    }
    Check ($bad.Count -eq 0) "server: $unit parses as a unit file ($($bad -join ' / '))"
}
$service = Read-Text (Join-Path $serverDir 'relay-queue.service')
Check ($service -match '\[Service\]' -and $service -match 'queue run' -and $service -match 'dashboard' -and $service -match '--env-file') 'server: the service runs queue run and the dashboard with an env file'
$timer = Read-Text (Join-Path $serverDir 'relay-queue.timer')
Check ($timer -match '\[Timer\]' -and $timer -match '5min' -and $timer -match 'Unit=relay-queue\.service') 'server: the timer starts the service every five minutes'
Check ((Read-Text (Join-Path $serverDir 'README.md')) -match 'What a person still does') 'server: README says what a person still does'
$service = Read-Text (Join-Path $serverDir 'relay-intake.service')
Check ($service -match 'relay-runner intake run' -and $service -match 'SuccessExitStatus=1 4' -and $service -match 'TimeoutStartSec=6h' -and $service -match '--env-file') 'server: the intake service runs intake run with a time limit'
$timer = Read-Text (Join-Path $serverDir 'relay-intake.timer')
Check ($timer -match 'OnCalendar=\*-\*-\* 21:00:00' -and $timer -match 'Persistent=false' -and $timer -match 'Unit=relay-intake\.service') 'server: the intake timer starts the service every evening'
$intakeDoc = Read-Text (Join-Path $relayRoot 'docs/INTAKE.md')
$missing = @(@('sources', 'mode', 'output', 'writeBack', 'comment', 'doneLabel', 'branchPrefix', 'maxTickets', 'maxMinutes', 'maxAttempts', 'web', 'allowUrls', 'allowPaths') | Where-Object { $intakeDoc -notmatch ('`' + $_ + '`') })
Check ($missing.Count -eq 0) "docs/INTAKE.md names every key of the intake block ($($missing -join ', '))"

# --- update-skills.ps1 against a fake upstream ---------------------------------

Write-Host ''
Write-Host '# update-skills'
$upstream = Join-Path $tmp 'upstream'
New-Item -ItemType Directory -Path (Join-Path $upstream 'skills/engineering/tdd') -Force | Out-Null
[System.IO.File]::WriteAllText((Join-Path $upstream 'skills/engineering/tdd/SKILL.md'), "---`nname: tdd`n---`nnew version`n", $utf8)
[System.IO.File]::WriteAllText((Join-Path $upstream 'LICENSE'), "MIT`n", $utf8)
Push-Location $upstream
try {
    Invoke-Git init -q -b main | Out-Null
    Invoke-Git config user.name 'upstream' | Out-Null
    Invoke-Git config user.email 'upstream@example.com' | Out-Null
    Invoke-Git add -A | Out-Null
    Invoke-Git commit -q -m 'skills' | Out-Null
    $upstreamCommit = (Invoke-Git rev-parse HEAD | Select-Object -First 1).Trim()
} finally { Pop-Location }
$vendorCopy = Join-Path $tmp 'vendor-copy'
& (Join-Path $relayRoot 'update-skills.ps1') -Source $upstream -VendorDir $vendorCopy | Out-Null
Check ((Read-Text (Join-Path $vendorCopy 'skills/tdd/SKILL.md')).Contains('new version')) 'update-skills copies the new skill version'
$manifest = Read-Text (Join-Path $vendorCopy 'SOURCE.json') | ConvertFrom-Json
Check ($manifest.commit -eq $upstreamCommit) 'update-skills records the upstream commit'
Check (Test-Path (Join-Path $vendorCopy 'LICENSE')) 'update-skills copies the license'

Write-Host ''
if ($script:failures -eq 0) {
    Write-Host 'All checks passed.' -ForegroundColor Green
    Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue
    exit 0
}
Write-Host "$($script:failures) check(s) failed. Test folder kept: $tmp" -ForegroundColor Red
exit 1
