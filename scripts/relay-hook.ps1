# Tool-call logger for relay, run as a PreToolUse hook by Claude Code and
# Copilot CLI while relay logging is on (relay.ps1 -Log). PreToolUse, because
# PostToolUse skips tool calls that fail.
#
# Reads the hook payload from stdin and appends one JSON line to
# $env:RELAY_LOG_DIR/tools.jsonl. It records which skill was used, either via
# a skill tool call or by reading a skills/<name>/SKILL.md file.
# Never fails: a logging problem must not disturb the agent.
$ErrorActionPreference = 'Stop'
try {
    if (-not $env:RELAY_LOG_DIR) { exit 0 }
    $raw = [Console]::In.ReadToEnd()
    if (-not $raw) { exit 0 }
    $p = $raw | ConvertFrom-Json

    # Claude Code and the VS Code-compatible Copilot format use snake_case,
    # Copilot's own format camelCase; toolArgs may be a JSON string.
    $tool = $p.tool_name
    if (-not $tool) { $tool = $p.toolName }
    $toolInput = $p.tool_input
    if ($null -eq $toolInput) { $toolInput = $p.toolArgs }
    if ($toolInput -is [string]) {
        try { $toolInput = $toolInput | ConvertFrom-Json } catch { $toolInput = [pscustomobject]@{ value = $toolInput } }
    }

    $skill = ''
    if ($tool -match 'skill' -and $toolInput) {
        foreach ($field in @('skill', 'name', 'skill_name', 'skillName', 'command')) {
            if ($toolInput.$field) { $skill = [string]$toolInput.$field; break }
        }
    }
    if (-not $skill -and $toolInput) {
        $text = ($toolInput | ConvertTo-Json -Depth 5 -Compress)
        if ($text -match 'skills[\\/]+([A-Za-z0-9._-]+)[\\/]+SKILL\.md') { $skill = $Matches[1] }
    }
    $skill = ($skill -replace '^/', '') -replace '^.*:', ''

    $session = $p.session_id
    if (-not $session) { $session = $p.sessionId }
    $entry = [pscustomobject][ordered]@{
        time          = (Get-Date).ToString('o')
        relaySession  = $env:RELAY_SESSION
        toolSession   = $session
        tool          = $tool
        skill         = $skill
        transcript    = $p.transcript_path
    }
    $line = ($entry | ConvertTo-Json -Compress) + "`n"
    $file = Join-Path $env:RELAY_LOG_DIR 'tools.jsonl'
    # Parallel tool calls run several hooks at once; on Windows the file is
    # then briefly locked by another hook, so retry instead of losing the line.
    $enc = New-Object System.Text.UTF8Encoding $false
    for ($try = 0; $try -lt 40; $try++) {
        try { [System.IO.File]::AppendAllText($file, $line, $enc); break }
        catch [System.IO.IOException] { Start-Sleep -Milliseconds (Get-Random -Minimum 10 -Maximum 60) }
    }
} catch {
    # Logging is best effort.
}
exit 0
