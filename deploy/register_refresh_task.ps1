# =============================================================================
# PROJECT : scorecard-311  |  deploy/register_refresh_task.ps1  (tasks 6, 29)
# Registers (or replaces) the Windows Scheduled Task that runs the DAILY
# pipeline refresh. Since the 2026-08 WSL migration the refresh itself is
# deploy/refresh.sh inside the Ubuntu distro; this task just invokes it through
# wsl.exe — the same pattern as the proven "WSL dev Backup" task. Run once in
# PowerShell from anywhere:
#   powershell -NoProfile -ExecutionPolicy Bypass -File deploy/register_refresh_task.ps1
# Override the time:
#   ... register_refresh_task.ps1 -Time 02:30
# Remove it:
#   Unregister-ScheduledTask -TaskName "Calgary311 Scorecard Refresh" -Confirm:$false
#
# Default cadence is DAILY at 03:00 with StartWhenAvailable, so a machine
# asleep at 03:00 catches up on wake. Logs: <repo>/logs/refresh-*.log in WSL.
# =============================================================================
param(
  [string]$Time     = "03:00",
  [string]$TaskName = "Calgary311 Scorecard Refresh",
  [string]$Distro   = "",   # derived from this script's UNC path unless given
  [string]$Refresh  = ""    # in-distro path to refresh.sh; likewise derived
)

# When run from the repo's WSL share (\wsl.localhost\<distro>\<path>\deploy\...),
# derive the distro name and the in-distro refresh.sh path from $PSScriptRoot so
# nothing machine-specific is hardcoded here.
if (-not $Distro -or -not $Refresh) {
  if ($PSScriptRoot -match '^\\\\wsl(\.localhost|\$)\\([^\\]+)\\(.*)$') {
    if (-not $Distro)  { $Distro  = $Matches[2] }
    if (-not $Refresh) { $Refresh = '/' + ($Matches[3] -replace '\\', '/') + '/refresh.sh' }
  } else {
    throw ('Run this script from the repo''s WSL share (\\wsl.localhost\<distro>\...\deploy) ' +
           'or pass -Distro and -Refresh explicitly.')
  }
}

# -e: run the command directly (no shell wrapper), exit code propagates.
$action = New-ScheduledTaskAction -Execute "wsl.exe" `
  -Argument ("-d {0} -e {1}" -f $Distro, $Refresh)
$trigger  = New-ScheduledTaskTrigger -Daily -At $Time
$settings = New-ScheduledTaskSettingsSet -StartWhenAvailable `
  -ExecutionTimeLimit (New-TimeSpan -Hours 6)

Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger `
  -Settings $settings -Force `
  -Description "scorecard-311 (WSL): trailing-6-month 311 re-ingest + full layer rebuild + shinylive redeploy" | Out-Null

Write-Output "Registered scheduled task '$TaskName' (daily at $Time, via wsl.exe -d $Distro)."
Write-Output "Logs: \\wsl.localhost\$Distro$($Refresh -replace '/deploy/refresh.sh','/logs' -replace '/','\')"
Write-Output "Run now to test:  Start-ScheduledTask -TaskName '$TaskName'"
Write-Output "Remove:           Unregister-ScheduledTask -TaskName '$TaskName' -Confirm:`$false"
