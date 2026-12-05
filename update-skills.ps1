# Updates the vendored copy of mattpocock/skills in vendor/mattpocock-skills.
#
# relay ships a pinned, tested copy of the skills it uses, so repositories
# work without plugin marketplaces (for example in companies). Run this to
# pull a newer version, review the diff, run the tests, commit, and then run
# install.ps1 in your repositories to roll it out.
#
# Usage:
#   .\update-skills.ps1                      latest main
#   .\update-skills.ps1 -Ref <tag or commit>
#   .\update-skills.ps1 -Add handoff         also vendor another skill
#
# Works with Windows PowerShell 5.1 and PowerShell 7. Needs git and network.
param(
    [string]$Ref = 'main',
    [string[]]$Add = @(),
    [string]$Source = 'https://github.com/mattpocock/skills',
    [string]$VendorDir = (Join-Path $PSScriptRoot 'vendor/mattpocock-skills')
)
$ErrorActionPreference = 'Stop'
$utf8 = New-Object System.Text.UTF8Encoding $false

# Git writes progress to stderr; in Windows PowerShell 5.1 that must not
# become a terminating error.
function Invoke-Git {
    $old = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try { $out = & git @args 2>&1 | ForEach-Object { "$_" } } finally { $ErrorActionPreference = $old }
    if ($LASTEXITCODE -ne 0) { throw "git $($args -join ' ') failed: $out" }
    return $out
}

$manifestPath = Join-Path $VendorDir 'SOURCE.json'
$skills = @('grilling', 'grill-me', 'research', 'domain-modeling', 'codebase-design', 'tdd',
            'diagnosing-bugs', 'code-review', 'pr', 'retro', 'writing-for-agents', 'handoff')
if (Test-Path $manifestPath) {
    $skills = @(([System.IO.File]::ReadAllText($manifestPath, $utf8) | ConvertFrom-Json).skills)
}
$skills = @($skills + $Add | Select-Object -Unique)

$tmp = Join-Path ([System.IO.Path]::GetTempPath()) ('relay-skills-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
try {
    Write-Host "Fetching $Source ($Ref)..."
    Invoke-Git clone -q $Source $tmp | Out-Null
    Invoke-Git -C $tmp checkout -q $Ref | Out-Null
    $commit = (Invoke-Git -C $tmp rev-parse HEAD | Select-Object -First 1).Trim()
    $date = (Invoke-Git -C $tmp log -1 --format=%cs | Select-Object -First 1).Trim()

    if (-not (Test-Path $VendorDir)) { New-Item -ItemType Directory -Path $VendorDir | Out-Null }
    $skillsDir = Join-Path $VendorDir 'skills'
    if (-not (Test-Path $skillsDir)) { New-Item -ItemType Directory -Path $skillsDir | Out-Null }

    $found = @()
    foreach ($name in $skills) {
        $match = Get-ChildItem (Join-Path $tmp 'skills') -Directory -Recurse |
                 Where-Object { $_.Name -eq $name -and (Test-Path (Join-Path $_.FullName 'SKILL.md')) } |
                 Select-Object -First 1
        if (-not $match) { Write-Host "  missing upstream: $name (kept the old copy if any)"; continue }
        $dest = Join-Path $skillsDir $name
        if (Test-Path $dest) { Remove-Item -Recurse -Force $dest }
        Copy-Item -Recurse $match.FullName $dest
        $found += $name
        Write-Host "  $name"
    }
    Copy-Item (Join-Path $tmp 'LICENSE') (Join-Path $VendorDir 'LICENSE') -Force

    $manifest = [pscustomobject][ordered]@{
        source = $Source
        ref    = $Ref
        commit = $commit
        date   = $date
        skills = $skills
    }
    [System.IO.File]::WriteAllText($manifestPath, ($manifest | ConvertTo-Json -Depth 5) + "`n", $utf8)

    Write-Host ""
    Write-Host "Vendored $($found.Count) skills from $commit ($date)."
    Write-Host "Next: review the diff, run tests/smoke.ps1, commit, then run install.ps1 in your repositories."
} finally {
    if (Test-Path $tmp) { Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue }
}
