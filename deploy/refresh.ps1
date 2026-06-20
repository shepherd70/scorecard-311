# =============================================================================
# PROJECT : scorecard-311  |  deploy/refresh.ps1  (tracker task 6)
# Scheduled pipeline refresh. The ingest is resumable and only re-pulls the
# trailing 6-month band, so this re-ingests recent requests and rebuilds the
# downstream layers (metrics -> equity test -> household demand -> trends ->
# demand coupling -> backlog aging -> spatial -> slim deploy DB), logging
# everything to logs/refresh-<timestamp>.log.
#
# Run by Windows Task Scheduler (see register_refresh_task.ps1), or manually:
#   powershell -NoProfile -ExecutionPolicy Bypass -File deploy/refresh.ps1
# Validate the orchestration without touching the portal/DB:
#   powershell -NoProfile -ExecutionPolicy Bypass -File deploy/refresh.ps1 -DryRun
#
# Note: the equity index (04) is a static 2021 dataset and is intentionally not
# refreshed here; run R/04_ingest_equity.R manually if it is ever updated.
# =============================================================================
param([switch]$DryRun)

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot   # project root = deploy/..
Set-Location $root

$logDir = Join-Path $root "logs"
if (-not (Test-Path $logDir)) { New-Item -ItemType Directory -Path $logDir | Out-Null }
$log = Join-Path $logDir ("refresh-{0}.log" -f (Get-Date -Format "yyyyMMdd-HHmmss"))
function Log($m) { "{0}  {1}" -f (Get-Date -Format "u"), $m | Tee-Object -FilePath $log -Append }

# Resolve Rscript (Task Scheduler may run with a minimal PATH).
$rscript = (Get-Command Rscript -ErrorAction SilentlyContinue).Source
if (-not $rscript) {
  $cand = Get-ChildItem "C:\Program Files\R\*\bin\Rscript.exe" -ErrorAction SilentlyContinue |
          Sort-Object FullName -Descending | Select-Object -First 1
  if ($cand) { $rscript = $cand.FullName }
}
if (-not $rscript) { Log "ERROR: Rscript not found on PATH or under C:\Program Files\R"; exit 2 }

$steps = @(
  "R/02_ingest_requests.R",   # trailing 6-month re-ingest (resumable)
  "R/03_build_metrics.R",     # rebuild scorecard / citywide / seasonality
  "R/05_equity_analysis.R",   # re-test equity on the updated scorecard
  "R/06_ingest_households.R", # recompute per-household demand on the new frame
  "R/07_trends.R",            # responsiveness-over-time cohort trends (task 23)
  "R/08_demand_coupling.R",   # demand-responsiveness coupling (task 24)
  "R/09_backlog_aging.R",     # open-backlog aging snapshot (task 25)
  "R/10_spatial.R",           # spatial hot-spots; needs scorecard from 03 (task 26)
  "deploy/build_deploy_db.R"  # refresh the slim deploy DB (manual redeploy)
)

Log "Refresh start (root=$root, Rscript=$rscript, dryRun=$DryRun)"
foreach ($s in $steps) {
  Log "STEP $s"
  if ($DryRun) { Log "  (dry run - skipped)"; continue }
  & $rscript $s *>> $log
  if ($LASTEXITCODE -ne 0) { Log "FAILED at $s (exit $LASTEXITCODE)"; exit 1 }
}
Log "Refresh complete OK"
