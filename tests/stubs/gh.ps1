# Stub for the GitHub CLI.
# RELAY_STUB_GH=ok  behaves like a logged-in gh: lists no PRs, records
#                   "pr create" and "pr edit" in the log and merges locally
#                   on "pr merge".
# anything else     behaves like gh without login: every call fails.
if ($env:RELAY_STUB_GH -ne 'ok') {
    [Console]::Error.WriteLine('gh stub: not logged in')
    exit 1
}
$cliArgs = @($args)
$joined = $cliArgs -join ' '
if ($joined -like 'auth status*') { exit 0 }
if ($joined -like 'pr list*') {
    # RELAY_STUB_PR_COUNT pretends that pull requests are already open.
    if ($env:RELAY_STUB_PR_COUNT) { Write-Output $env:RELAY_STUB_PR_COUNT } else { Write-Output '0' }
    exit 0
}
# RELAY_STUB_PR_BODY names a file with the body of the open pull request.
if ($joined -like 'pr view*') {
    if ($env:RELAY_STUB_PR_BODY -and (Test-Path $env:RELAY_STUB_PR_BODY)) { Write-Output ([System.IO.File]::ReadAllText($env:RELAY_STUB_PR_BODY)) }
    exit 0
}
# The last body sent with --body-file is kept next to the log for the checks.
$bodyIndex = [array]::IndexOf($cliArgs, '--body-file')
if ($bodyIndex -ge 0) { Copy-Item $cliArgs[$bodyIndex + 1] ($env:RELAY_STUB_LOG + '.body') -Force }
if ($joined -like 'pr edit*') {
    Add-Content -Path $env:RELAY_STUB_LOG -Value "gh|pr edit|$joined"
    exit 0
}
if ($joined -like 'pr create*') {
    $body = ''
    $i = [array]::IndexOf($cliArgs, '--body-file')
    if ($i -ge 0) { $body = [System.IO.File]::ReadAllText($cliArgs[$i + 1]) -replace "`r?`n", ' ' }
    Add-Content -Path $env:RELAY_STUB_LOG -Value "gh|pr create|$joined|body=$body"
    exit 0
}
if ($joined -like 'pr merge*') {
    # The PR would merge on GitHub; here the local main merges and pushes.
    $branch = $cliArgs[2]
    & git merge -q --no-edit $branch 2>&1 | Out-Null
    & git push -q 2>&1 | Out-Null
    Add-Content -Path $env:RELAY_STUB_LOG -Value "gh|pr merge|$branch"
    exit 0
}
exit 0
