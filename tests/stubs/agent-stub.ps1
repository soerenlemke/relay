# Fake agent CLI used by the smoke test instead of Copilot CLI or Claude Code.
# It logs its arguments and imitates what each role would do to the files,
# so the relay scripts can be tested end to end without any AI service.
param([string]$Tool)
$cliArgs = $args

# "plugin list": report the skills plugin when the test says it is installed.
if ($cliArgs.Count -ge 2 -and $cliArgs[0] -eq 'plugin' -and $cliArgs[1] -eq 'list') {
    if ($env:RELAY_STUB_SKILLS -eq '1') { Write-Output 'mattpocock-skills@mattpocock (enabled)' }
    exit 0
}

$role = ''
$prompt = ''
$oneShot = $false
for ($i = 0; $i -lt $cliArgs.Count; $i++) {
    $a = [string]$cliArgs[$i]
    if ($a -match '^--agent=(.+)$') { $role = $Matches[1] }
    elseif ($a -eq '--agent') { $role = [string]$cliArgs[$i + 1]; $i++ }
    elseif ($a -eq '-i') { $prompt = [string]$cliArgs[$i + 1]; $i++ }
    elseif ($a -eq '-p') { $prompt = [string]$cliArgs[$i + 1]; $oneShot = $true; $i++ }
    # Grok Build gets the agent's instructions as rules instead of an agent name.
    elseif ($a -eq '--rules') {
        if ([string]$cliArgs[$i + 1] -match '^You (are|help) the (\w+)') { $role = $Matches[2] }
        $i++
    }
    elseif ($a -eq '--model' -or $a -eq '--permission-mode' -or $a -eq '--max-turns' -or $a -eq '-m' -or
            $a -eq '--output-format' -or $a -eq '--disallowed-tools' -or $a -eq '--allowedTools' -or $a -eq '--disallowedTools') { $i++ }
    elseif (-not $a.StartsWith('-')) { $prompt = $a }
}
$resume = $cliArgs -contains '--continue'

# One log line per call: multi-line arguments (Grok rules) are flattened.
$joinedArgs = ($cliArgs -join ' ') -replace "\r?\n", ' '
Add-Content -Path $env:RELAY_STUB_LOG -Value "$Tool|$role|$resume|$prompt|$(Get-Location)|$joinedArgs"

# One-shot job: save the review feedback.
if ($oneShot -and $prompt -match 'to (\.relay/feedback\.md)') {
    if ($env:RELAY_STUB_NO_FEEDBACK -ne '1') {
        [System.IO.File]::WriteAllText((Join-Path (Get-Location) $Matches[1]), "Fix the stub.`n", (New-Object System.Text.UTF8Encoding $false))
    }
    exit 0
}

# One-shot job: write the PR body file named in the prompt.
if ($oneShot -and $prompt -match 'to (docs/\.relay-pr-body\.md)') {
    $bodyPath = Join-Path (Get-Location) $Matches[1]
    [System.IO.File]::WriteAllText($bodyPath, "## Summary`n`nstub body`n`nGenerated with [Claude Code](https://claude.com/claude-code)`n", (New-Object System.Text.UTF8Encoding $false))
    exit 0
}

# One-shot lessons job (spec 006): the input file must be there.
# RELAY_STUB_LESSONS=none answers "No lessons.", =bad gives no lesson
# heading, =fail exits with an error.
if ($oneShot -and $role -eq 'review' -and $prompt -match 'lessons-input') {
    if ($env:RELAY_STUB_LESSONS -eq 'fail') { Write-Output 'stub lessons failure'; exit 1 }
    if (-not (Test-Path (Join-Path (Get-Location) '.relay/lessons-input.md'))) { Write-Output 'no lessons input file'; exit 1 }
    $answer = "Here are the lessons.`n`n### L1 - Run the check before handing over`n`n- **Seen in:** 090-t1 (1)`n- **Kind:** rule`n- **Change:** AGENTS.md: run the test command before you finish.`n- **Why:** the first build failed the check."
    if ($env:RELAY_STUB_LESSONS -eq 'none') { $answer = 'No lessons.' }
    elseif ($env:RELAY_STUB_LESSONS -eq 'bad') { $answer = 'I have some thoughts.' }
    $fmt = [array]::IndexOf($cliArgs, '--output-format')
    if ($Tool -eq 'claude' -and $fmt -ge 0 -and $cliArgs[$fmt + 1] -eq 'json') {
        $obj = [pscustomobject]@{ type = 'result'; result = $answer; total_cost_usd = 0.01; usage = [pscustomobject]@{ input_tokens = 100; output_tokens = 20; cache_read_input_tokens = 5 } }
        Write-Output (ConvertTo-Json -InputObject $obj -Compress)
    } else { Write-Output $answer }
    exit 0
}

# One-shot review in autopilot: answer with a verdict line.
# RELAY_STUB_VERDICT=changes asks for changes, =none gives no verdict.
# RELAY_STUB_CHANGES_SPEC=007 asks for changes only when the prompt names that spec.
if ($oneShot -and $role -eq 'review' -and $prompt -match 'Verdict: ship') {
    $changesHere = $env:RELAY_STUB_CHANGES_SPEC -and $prompt -match ('specs/' + $env:RELAY_STUB_CHANGES_SPEC + '-')
    $answer = ''
    if ($env:RELAY_STUB_VERDICT -eq 'changes' -or $changesHere) { $answer = "Findings.`nVerdict: changes`n`n## Feedback for the build agent`n`nFix the stub." }
    elseif ($env:RELAY_STUB_VERDICT -ne 'none') { $answer = "Looks good.`nVerdict: ship" }
    # Claude Code with --output-format json: one object with result, cost and usage.
    $fmt = [array]::IndexOf($cliArgs, '--output-format')
    if ($Tool -eq 'claude' -and $fmt -ge 0 -and $cliArgs[$fmt + 1] -eq 'json') {
        $obj = [pscustomobject]@{ type = 'result'; result = $answer; total_cost_usd = 0.01; usage = [pscustomobject]@{ input_tokens = 100; output_tokens = 20; cache_read_input_tokens = 5 } }
        Write-Output (ConvertTo-Json -InputObject $obj -Compress)
    } elseif ($answer) { Write-Output $answer }
    exit 0
}

$utf8 = New-Object System.Text.UTF8Encoding $false

# Logging on: imitate the tool hook the real CLIs run from
# .claude/settings.local.json. The review agent "uses" the code-review skill:
# Claude Code via its skill tool (snake_case payload), Copilot CLI by reading
# the SKILL.md file (camelCase payload, toolArgs as a JSON string).
$localSettings = Join-Path (Get-Location) '.claude/settings.local.json'
if ($role -and (Test-Path $localSettings)) {
    $hooks = ([System.IO.File]::ReadAllText($localSettings, $utf8) | ConvertFrom-Json).hooks.PreToolUse
    foreach ($h in @($hooks)) {
        $command = [string]$h.hooks[0].command
        if ($command -notmatch '^(\S+) .*-File "([^"]+)"') { continue }
        $hookExe = $Matches[1]
        $hookScript = $Matches[2]
        $payloads = @()
        if ($Tool -eq 'claude') {
            $payloads += '{"session_id":"cs1","transcript_path":"/tmp/cs1.jsonl","tool_name":"Read","tool_input":{"file_path":"src/main.rs"}}'
            if ($role -eq 'review') { $payloads += '{"session_id":"cs1","transcript_path":"/tmp/cs1.jsonl","tool_name":"Skill","tool_input":{"skill":"code-review"}}' }
        } else {
            $payloads += '{"sessionId":"cp1","toolName":"view","toolArgs":"{\"path\":\"src/main.rs\"}"}'
            if ($role -eq 'review') { $payloads += '{"sessionId":"cp1","toolName":"view","toolArgs":"{\"path\":\".claude\\\\skills\\\\code-review\\\\SKILL.md\"}"}' }
        }
        # A separate process, like the real CLIs: the hook reads its stdin.
        foreach ($payload in $payloads) { $payload | & $hookExe -NoProfile -ExecutionPolicy Bypass -File $hookScript }
    }
}

# Ticket intake (spec 007): research one ticket without a person. The prompt
# names the ticket file and the spec number.
# RELAY_STUB_INTAKE=outside also writes a file outside docs/, =nospec writes
# no spec, =fail exits with an error. RELAY_STUB_INTAKE_KEY=issues:11 limits
# that to the ticket with this key.
if ($role -eq 'research' -and $prompt -match '\.relay/ticket\.md' -and $prompt -match 'Use the spec number (\d{3})') {
    $number = $Matches[1]
    $here = (Get-Location).Path
    $misbehave = [string]$env:RELAY_STUB_INTAKE
    if ($env:RELAY_STUB_INTAKE_KEY) {
        $ticketText = [System.IO.File]::ReadAllText((Join-Path $here '.relay/ticket.md'), $utf8)
        if (-not $ticketText.StartsWith("Key: $($env:RELAY_STUB_INTAKE_KEY)`n")) { $misbehave = '' }
    }
    if ($misbehave -eq 'fail') { Write-Output 'Working on it.'; Write-Output 'stub research failure'; exit 1 }
    foreach ($dir in @('docs/research', 'docs/specs')) {
        if (-not (Test-Path (Join-Path $here $dir))) { New-Item -ItemType Directory -Path (Join-Path $here $dir) -Force | Out-Null }
    }
    [System.IO.File]::WriteAllText((Join-Path $here "docs/research/$number-ticket.md"), "# $number - Ticket research`n`nFindings from the stub.`n`nSecond paragraph.`n", $utf8)
    if ($prompt -notmatch 'Do not write a spec' -and $misbehave -ne 'nospec') {
        $spec = @(
            "# $number - Ticket feature", '',
            '**Status:** approved', '',
            '## Goal', '', 'Do what the ticket asks for.', '',
            '## Tasks', '',
            '### [ ] Task 1 - Ticket step', '',
            '- **Files:** `ticket.txt` (create)', '- **Do:** write it', '- **Tests at:** the file',
            '- **Acceptance:**', '  - [ ] works', '',
            '## Open questions', '',
            '- **Which colour?** Recommendation: blue.', '',
            '## Implementation notes', ''
        ) -join "`n"
        [System.IO.File]::WriteAllText((Join-Path $here "docs/specs/$number-ticket.md"), $spec, $utf8)
    }
    if ($misbehave -eq 'outside') {
        New-Item -ItemType Directory -Path (Join-Path $here 'src') -Force | Out-Null
        [System.IO.File]::WriteAllText((Join-Path $here 'src/evil.txt'), "outside`n", $utf8)
    }
    exit 0
}

if ($role -eq 'research') {
    $spec = @(
        '# 001 - Demo feature', '',
        '**Status:** approved', '',
        '## Tasks', '',
        '### [ ] Task 1 - First step', '',
        '- **Files:** `task1.txt` (create)', '- **Do:** write it', '- **Tests at:** the file',
        '- **Acceptance:**', '  - [ ] works', '',
        '### [ ] Task 2 - Second step', '',
        '- **Files:** `task2.txt` (create), `task2-extra.txt` (create)', '- **Do:** write it', '- **Tests at:** the file', '- **Model:** fast-model',
        '- **Acceptance:**', '  - [ ] works', '  - [ ] (manual) look at it', '',
        '## Implementation notes', ''
    ) -join "`n"
    [System.IO.File]::WriteAllText((Join-Path (Get-Location) 'docs/specs/001-demo.md'), $spec, $utf8)
}

if ($role -eq 'build' -and -not $resume -and $prompt -match 'Implement task (\d+) of (\S+?\.md)') {
    $task = $Matches[1]
    $specPath = Join-Path (Get-Location) $Matches[2]
    $text = [System.IO.File]::ReadAllText($specPath, $utf8)
    $text = $text.Replace("### [ ] Task $task ", "### [x] Task $task ")
    [System.IO.File]::WriteAllText($specPath, $text, $utf8)
    [System.IO.File]::WriteAllText((Join-Path (Get-Location) "task$task.txt"), "done`n", $utf8)
    # Keep the answers file the build got, for the question channel checks.
    $answersFile = Join-Path (Get-Location) '.relay/answers.md'
    if (Test-Path $answersFile) { Copy-Item $answersFile ($env:RELAY_STUB_LOG + '.answers') -Force }
    # RELAY_STUB_MOVE=from|to: the build also renames a file (gates must see both paths).
    if ($env:RELAY_STUB_MOVE -match '^(.+)\|(.+)$') { & git mv $Matches[1] $Matches[2] 2>&1 | Out-Null }
}
