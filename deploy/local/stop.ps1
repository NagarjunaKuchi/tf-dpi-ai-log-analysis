# Stops the local test stack; your PostgreSQL is not touched. Must run on Windows PowerShell 5.1: keep this file ASCII-only.
. (Join-Path $PSScriptRoot 'common.ps1')
if (-not (Test-Path $SettingsFile)) { Stop-WithMessage 'Nothing to stop: start-local.cmd has not been run yet.' }
Invoke-Compose @('down', '--remove-orphans')
if ($LASTEXITCODE -ne 0) { Stop-WithMessage 'Could not stop the stack (reason above). Is Docker running?' }
Write-Host 'Stopped. The downloaded models and your database are kept.'
