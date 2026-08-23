#!/usr/bin/env bash
# =============================================================================
# PROJECT : scorecard-311  |  deploy/refresh.sh  (tracker tasks 6, 29)
# Scheduled pipeline refresh + serverless redeploy — WSL/Linux port of the
# retired deploy/refresh.ps1 (see docs/refresh-postmortem-2026-08-23.md for why
# the PowerShell version never completed a scheduled run). Re-ingests the
# trailing 6-month band, rebuilds the downstream layers (metrics -> equity ->
# household demand -> trends -> demand coupling -> backlog aging -> spatial),
# rebuilds the serverless shinylive bundle, and publishes it to Cloudflare
# Pages so https://calgary311.krevian.com reflects the new data.
#
# Run by a Windows Scheduled Task through WSL (see register_refresh_task.ps1),
# or manually:            deploy/refresh.sh
# Orchestration dry run:  deploy/refresh.sh --dry-run
#
# Logging contract (the part the .ps1 got wrong):
#  - every step's stdout+stderr is tee'd into logs/refresh-<timestamp>.log
#  - any failure logs "FAILED at <step> (exit N)" via an EXIT trap — the script
#    cannot die without leaving a diagnosis in the log
#  - "Refresh complete OK" appears if and only if the Cloudflare publish
#    succeeded
# Notes:
#  - Requires YYC_APP_TOKEN in ~/.Renviron (read by R, not by this script).
#  - Cloudflare auth: wrangler OAuth credentials for this Linux user
#    (`npx wrangler login`), auto-refreshed. If deploy fails on auth, re-login.
#  - The equity index (04) is a static 2021 dataset; not refreshed here.
# =============================================================================
set -euo pipefail

DRY_RUN=0
[[ "${1:-}" == "--dry-run" ]] && DRY_RUN=1

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

CF_PROJECT="calgary-311-scorecard"
CF_ACCOUNT="359fddafc55fdd4e4ab82209719d4f88"
SITE_DIR="$ROOT/deploy/shinylive_build/site"

mkdir -p "$ROOT/logs"
LOG="$ROOT/logs/refresh-$(date +%Y%m%d-%H%M%S).log"
log() { printf '%s  %s\n' "$(date -u '+%Y-%m-%d %H:%M:%SZ')" "$*" | tee -a "$LOG"; }

# The whole point of this port: no exit path may be silent. Any error (set -e),
# unbound variable, or failed step lands here and is written to the log.
CURRENT_STEP="startup"
on_exit() {
  local code=$?
  if [[ $code -ne 0 ]]; then
    log "FAILED at $CURRENT_STEP (exit $code)"
  fi
}
trap on_exit EXIT

# Resolve Rscript / npx (a scheduled `wsl.exe -- bash` gets a login-ish PATH,
# but be explicit anyway, mirroring the minimal-PATH concern of the .ps1).
RSCRIPT="$(command -v Rscript || true)"
[[ -z "$RSCRIPT" ]] && { CURRENT_STEP="resolve Rscript"; log "ERROR: Rscript not found on PATH"; exit 2; }
NPX="$(command -v npx || true)"
if [[ -z "$NPX" ]] && [[ -d "$HOME/.nvm/versions/node" ]]; then
  NPX="$(ls -d "$HOME"/.nvm/versions/node/*/bin/npx 2>/dev/null | sort -V | tail -1 || true)"
fi

# Data layers, then the serverless bundle. Each must exit 0 or the refresh
# fails fast (set -e) — and unlike the .ps1, R output in the log is a feature.
STEPS=(
  "R/02_ingest_requests.R"        # trailing 6-month re-ingest (resumable)
  "R/03_build_metrics.R"          # rebuild scorecard / citywide / seasonality
  "R/05_equity_analysis.R"        # re-test equity on the updated scorecard
  "R/06_ingest_households.R"      # recompute per-household demand
  "R/07_trends.R"                 # cohort trends (task 23)
  "R/08_demand_coupling.R"        # demand-responsiveness coupling (task 24)
  "R/09_backlog_aging.R"          # open-backlog aging snapshot (task 25)
  "R/10_spatial.R"                # spatial hot-spots (task 26)
  "deploy/build_shinylive_data.R" # precompute KM curves -> slim DB (<25 MiB)
  "deploy/build_shinylive_app.R"  # assemble self-contained app dir
  "deploy/export_shinylive.R"     # shinylive::export -> site + _headers
)

log "Refresh start (root=$ROOT, Rscript=$RSCRIPT, npx=${NPX:-MISSING}, dryRun=$DRY_RUN)"
for s in "${STEPS[@]}"; do
  CURRENT_STEP="$s"
  log "STEP $s"
  if [[ $DRY_RUN -eq 1 ]]; then log "  (dry run - skipped)"; continue; fi
  "$RSCRIPT" "$s" >>"$LOG" 2>&1
done

# Publish to Cloudflare Pages PRODUCTION. --branch main forces a production
# deployment; --commit-dirty avoids a prompt from gitignored build artifacts.
CURRENT_STEP="Cloudflare Pages deploy ($CF_PROJECT)"
log "STEP Cloudflare Pages deploy ($CF_PROJECT)"
if [[ $DRY_RUN -eq 1 ]]; then
  log "  (dry run - would run: $NPX --yes wrangler pages deploy \"$SITE_DIR\" --project-name $CF_PROJECT --branch main)"
elif [[ -z "$NPX" ]]; then
  log "FAILED: npx not found; data + site rebuilt but NOT published. Install Node or deploy manually (see DEPLOY.md)."
  exit 1
elif [[ ! -d "$SITE_DIR" ]]; then
  log "FAILED: export missing at $SITE_DIR; nothing to publish."
  exit 1
else
  CLOUDFLARE_ACCOUNT_ID="$CF_ACCOUNT" "$NPX" --yes wrangler pages deploy "$SITE_DIR" \
    --project-name "$CF_PROJECT" --branch main --commit-dirty=true >>"$LOG" 2>&1
fi

CURRENT_STEP="done"
log "Refresh complete OK (https://calgary311.krevian.com published)"
