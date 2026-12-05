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
    elseif ($a -eq '--model' -or $a -eq '--permission-mode') { $i++ }
    elseif (-not $a.StartsWith('-')) { $prompt = $a }
}
$resume = $cliArgs -contains '--continue'

Add-Content -Path $env:RELAY_STUB_LOG -Value "$Tool|$role|$resume|$prompt|$(Get-Location)|$($cliArgs -join ' ')"

# One-shot job: write the PR body file named in the prompt.
if ($oneShot -and $prompt -match 'to (docs/\.relay-pr-body\.md)') {
    $bodyPath = Join-Path (Get-Location) $Matches[1]
    [System.IO.File]::WriteAllText($bodyPath, "## Summary`n`nstub body`n", (New-Object System.Text.UTF8Encoding $false))
    exit 0
}

$utf8 = New-Object System.Text.UTF8Encoding $false

if ($role -eq 'research') {
    $spec = @(
        '# 001 - Demo feature', '',
        '**Status:** approved', '',
        '## Tasks', '',
        '### [ ] Task 1 - First step', '',
        '- **Acceptance:**', '  - [ ] works', '',
        '### [ ] Task 2 - Second step', '',
        '- **Acceptance:**', '  - [ ] works', '',
        '## Implementation notes', ''
    ) -join "`n"
    [System.IO.File]::WriteAllText((Join-Path (Get-Location) 'docs/specs/001-demo.md'), $spec, $utf8)
}

if ($role -eq 'build' -and -not $resume -and $prompt -match 'Implement task (\d+) of (\S+)') {
    $task = $Matches[1]
    $specPath = Join-Path (Get-Location) $Matches[2]
    $text = [System.IO.File]::ReadAllText($specPath, $utf8)
    $text = $text.Replace("### [ ] Task $task ", "### [x] Task $task ")
    [System.IO.File]::WriteAllText($specPath, $text, $utf8)
    [System.IO.File]::WriteAllText((Join-Path (Get-Location) "task$task.txt"), "done`n", $utf8)
}
