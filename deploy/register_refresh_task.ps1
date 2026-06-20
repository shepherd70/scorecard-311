# =============================================================================
# PROJECT : scorecard-311  |  deploy/register_refresh_task.ps1  (tracker task 6)
# Registers (or updates) a Windows Scheduled Task that runs deploy/refresh.ps1 on
# a schedule. Run once in PowerShell from anywhere:
#   powershell -NoProfile -ExecutionPolicy Bypass -File deploy/register_refresh_task.ps1
# Override the time / cadence:
#   ... register_refresh_task.ps1 -Time 02:30
# Remove it:
#   Unregister-ScheduledTask -TaskName "Calgary311 Scorecard Refresh" -Confirm:$false
#
# Default cadence is DAILY: the metric rebuild takes minutes, and 311 data only
# turns over day-to-day, so daily keeps the scorecard current without redundant
# compute. (For a more frequent ingest, point a second, ingest-only task at
# R/02_ingest_requests.R.)
# =============================================================================
param(
  [string]$Time     = "03:00",
  [string]$TaskName = "Calgary311 Scorecard Refresh"
)

$root    = Split-Path -Parent $PSScriptRoot
$refresh = Join-Path $root "deploy\refresh.ps1"
if (-not (Test-Path $refresh)) { throw "refresh.ps1 not found at $refresh" }

$action = New-ScheduledTaskAction -Execute "powershell.exe" `
  -Argument ("-NoProfile -ExecutionPolicy Bypass -File `"{0}`"" -f $refresh)
$trigger  = New-ScheduledTaskTrigger -Daily -At $Time
$settings = New-ScheduledTaskSettingsSet -StartWhenAvailable `
  -ExecutionTimeLimit (New-TimeSpan -Hours 6)

Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger `
  -Settings $settings -Force `
  -Description "scorecard-311: trailing-6-month 311 re-ingest + scorecard/equity/household rebuild" | Out-Null

Write-Output "Registered scheduled task '$TaskName' (daily at $Time)."
Write-Output "Logs: $root\logs\refresh-*.log"
Write-Output "Run now to test:  Start-ScheduledTask -TaskName '$TaskName'"
Write-Output "Remove:           Unregister-ScheduledTask -TaskName '$TaskName' -Confirm:`$false"
