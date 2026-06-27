# =============================================================================
# PROJECT : scorecard-311  |  deploy/refresh.ps1  (tracker tasks 6, 29)
# Scheduled pipeline refresh + serverless redeploy. The ingest is resumable and
# only re-pulls the trailing 6-month band, so this re-ingests recent requests and
# rebuilds the downstream layers (metrics -> equity test -> household demand ->
# trends -> demand coupling -> backlog aging -> spatial), then rebuilds the
# serverless shinylive bundle and PUBLISHES it to Cloudflare Pages so the live
# dashboard (https://calgary311.krevian.com) reflects the new data. Everything is
# logged to logs/refresh-<timestamp>.log.
#
# Run by Windows Task Scheduler (see register_refresh_task.ps1), or manually:
#   powershell -NoProfile -ExecutionPolicy Bypass -File deploy/refresh.ps1
# Validate the orchestration without touching the portal/DB/Cloudflare:
#   powershell -NoProfile -ExecutionPolicy Bypass -File deploy/refresh.ps1 -DryRun
#
# Notes:
#  - The scheduled task runs as the registering user (sheph), so the Cloudflare
#    deploy reuses that user's `wrangler login` credentials (auto-refreshed). If
#    the daily deploy ever fails on auth, re-run `npx wrangler login` once.
#  - The equity index (04) is a static 2021 dataset and is intentionally not
#    refreshed here; run R/04_ingest_equity.R manually if it is ever updated.
#  - The legacy shinyapps.io slim DB (deploy/build_deploy_db.R) is NO LONGER built
#    here -- Cloudflare serverless is the production target. To redeploy that
#    superseded app, run build_deploy_db.R + deploy.R manually (see DEPLOY.md).
# =============================================================================
param([switch]$DryRun)

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot   # project root = deploy/..
Set-Location $root

$CF_PROJECT = "calgary-311-scorecard"
$CF_ACCOUNT = "359fddafc55fdd4e4ab82209719d4f88"
$SITE_DIR   = Join-Path $root "deploy\shinylive_build\site"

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

# Resolve npx for the Cloudflare Pages deploy (same minimal-PATH concern).
$npx = (Get-Command npx.cmd -ErrorAction SilentlyContinue).Source
if (-not $npx) {
  foreach ($c in @("C:\nvm4w\nodejs\npx.cmd", "$env:ProgramFiles\nodejs\npx.cmd", "$env:APPDATA\npm\npx.cmd")) {
    if (Test-Path $c) { $npx = $c; break }
  }
}

# Data layers, then the serverless bundle (precompute KM curves -> assemble app
# dir -> shinylive::export). Each must exit 0 or the whole refresh fails fast.
$steps = @(
  "R/02_ingest_requests.R",        # trailing 6-month re-ingest (resumable)
  "R/03_build_metrics.R",          # rebuild scorecard / citywide / seasonality
  "R/05_equity_analysis.R",        # re-test equity on the updated scorecard
  "R/06_ingest_households.R",      # recompute per-household demand on the new frame
  "R/07_trends.R",                 # responsiveness-over-time cohort trends (task 23)
  "R/08_demand_coupling.R",        # demand-responsiveness coupling (task 24)
  "R/09_backlog_aging.R",          # open-backlog aging snapshot (task 25)
  "R/10_spatial.R",                # spatial hot-spots; needs scorecard from 03 (task 26)
  "deploy/build_shinylive_data.R", # serverless: precompute KM curves -> slim DB (<25 MiB)
  "deploy/build_shinylive_app.R",  # serverless: assemble self-contained app dir
  "deploy/export_shinylive.R"      # serverless: shinylive::export -> site + _headers
)

Log "Refresh start (root=$root, Rscript=$rscript, npx=$npx, dryRun=$DryRun)"
foreach ($s in $steps) {
  Log "STEP $s"
  if ($DryRun) { Log "  (dry run - skipped)"; continue }
  & $rscript $s *>> $log
  if ($LASTEXITCODE -ne 0) { Log "FAILED at $s (exit $LASTEXITCODE)"; exit 1 }
}

# Publish the freshly-exported static site to Cloudflare Pages PRODUCTION.
# --branch main forces a production deployment (else wrangler infers the current
# git branch and would publish a preview); --commit-dirty avoids a prompt from the
# gitignored build artifacts making the repo look dirty.
Log "STEP Cloudflare Pages deploy ($CF_PROJECT)"
if ($DryRun) {
  Log ("  (dry run - would run: {0} --yes wrangler pages deploy `"{1}`" --project-name {2} --branch main)" -f $npx, $SITE_DIR, $CF_PROJECT)
} elseif (-not $npx) {
  Log "FAILED: npx not found; data + site rebuilt but NOT published. Install Node or run the deploy manually (see DEPLOY.md)."
  exit 1
} elseif (-not (Test-Path $SITE_DIR)) {
  Log "FAILED: export missing at $SITE_DIR; nothing to publish."
  exit 1
} else {
  $env:CLOUDFLARE_ACCOUNT_ID = $CF_ACCOUNT
  & $npx --yes wrangler pages deploy "$SITE_DIR" --project-name $CF_PROJECT --branch main --commit-dirty=true *>> $log
  if ($LASTEXITCODE -ne 0) { Log "FAILED Cloudflare deploy (exit $LASTEXITCODE). If auth-related, re-run 'npx wrangler login'."; exit 1 }
}

Log "Refresh complete OK (https://calgary311.krevian.com published)"
