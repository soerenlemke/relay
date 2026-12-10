# Stub for a project's check command (format check, lint or test), used by
# the autopilot part of the smoke test. RELAY_STUB_CHECK=fail makes it fail.
# RELAY_STUB_CHECK_ONCE=<path>: fail once (until that marker file exists).
if ($env:RELAY_STUB_CHECK_ONCE -and -not (Test-Path $env:RELAY_STUB_CHECK_ONCE)) {
    New-Item -ItemType File -Path $env:RELAY_STUB_CHECK_ONCE | Out-Null
    Write-Output "checkcmd $($args -join ' '): 1 test failed"
    exit 1
}
if ($env:RELAY_STUB_CHECK -eq 'fail') {
    Write-Output "checkcmd $($args -join ' '): 1 test failed"
    exit 1
}
Write-Output "checkcmd $($args -join ' '): ok"
exit 0
