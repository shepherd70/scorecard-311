# Calgary 311 Response Times

[![CI](https://github.com/shepherd70/scorecard-311/actions/workflows/ci.yml/badge.svg)](https://github.com/shepherd70/scorecard-311/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

How long does the City of Calgary take to close 311 service requests — and
which communities wait longer, for which request types?

**Live dashboard:** https://calgary311.krevian.com — serverless
[shinylive](https://posit-dev.github.io/r-shinylive/) (webR/WebAssembly) on
Cloudflare Pages; runs entirely in the browser, refreshed daily.

This is descriptive measurement, not a rating: resolution-time estimates and
within-category ranks, no scores or targets. Full methodology in
[docs/methods.md](docs/methods.md); findings narrative in
[docs/scorecard-311-data-story.md](docs/scorecard-311-data-story.md).
(The repo, table, and file names keep the historical working name `scorecard`.)

## What it shows

- **Censoring-aware medians.** Open requests are right-censored, not dropped:
  each category × community cell gets a Kaplan–Meier median with 95% CI beside
  the naive median. The gap between them flags chronic backlogs.
- **Comparisons stay within request type**, on cells with n ≥ 30, with a flag
  marking which ranks are statistically distinguishable from citywide.
- **Scope and seasonality are explicit**: inquiry/feedback/capital categories
  are excluded from ranking, snow/ice services are scored in-season only, and
  both policies write auditable records to `output/`.
- **Four extended layers**: per-category trends since 2016, demand–load
  coupling, live open-backlog aging, and spatial hot-spot clustering.
- **Equity overlay**: within-category ranks tested against the Calgary Equity
  Index. Current read: no systematic citywide association — the geography of
  slowness is operational, not socioeconomic.

## Data

[311 Service Requests](https://data.calgary.ca/Services-and-Amenities/311-Service-Requests/iahh-g8bj)
(`iahh-g8bj`, data.calgary.ca), ingested from 2016-01-01 onward — ~5.4M rows,
growing with the daily refresh. Auxiliary datasets: Calgary Equity Index
(`xeek-u7v8`, 2021) and census household counts (`msjx-5ygv`, 2021).
Contains information licensed under the
[Open Government Licence – City of Calgary](https://data.calgary.ca/stories/s/Open-Calgary-Terms-of-Use/u45n-7awa).

## Quickstart

```r
# in the project root (renv auto-bootstraps)
renv::restore()
```

Add a free [Socrata app token](https://evergreen.data.socrata.com/signup) to
`~/.Renviron` (`YYC_APP_TOKEN=...`), restart R, then run the pipeline:

| Step | Script | Builds | Runtime |
|------|--------|--------|---------|
| 1 | `R/01_discover_schema.R` | schema check vs `config/column_map.R` | seconds |
| 2 | `R/02_ingest_requests.R` | `data/processed/yyc311.sqlite` (resumable; re-runs touch only the trailing 6 months) | hours first run |
| 3 | `R/03_build_metrics.R` | `scorecard`, `citywide`, classification + seasonality audits | minutes |
| 4 | `R/04_ingest_equity.R` | equity index + community crosswalk | seconds |
| 5 | `R/05_equity_analysis.R` | equity association test | seconds |
| 6 | `R/06_ingest_households.R` | per-1,000-household demand rates | seconds |
| 7 | `R/07_trends.R` | KM medians by request-year cohort, Theil–Sen slopes | minutes |
| 8 | `R/08_demand_coupling.R` | monthly inflow vs cohort resolution time | minute |
| 9 | `R/09_backlog_aging.R` | open-request age distribution + leaderboard | seconds |
| 10 | `R/10_spatial.R` | Moran's I + Getis–Ord Gi* hot spots | minutes |

Each step writes to SQLite and `output/*.csv`. Tests: `Rscript tests/test_<name>.R`
(metrics, db, classify, seasonal, equity, households, trends, coupling,
backlog, spatial).

Run the dashboard locally with `shiny::runApp("shiny")`, or `app.R` for the
deploy bundle.

## Layout

```
config/          column map, request-type classifier, seasonal policy
R/00..10_*.R     pipeline: setup → ingest → metrics → equity → households → extended layers
R/fn/            pure functions per layer (Roxygen2)
shiny/           bslib dashboard; one module per tab
tests/           per-layer Rscript tests
deploy/          shinylive build + Cloudflare publish, scheduled refresh, DEPLOY.md
docs/            methods, data story, dev tracker, postmortems
data/processed/  yyc311.sqlite (gitignored)   output/  CSVs (gitignored)
```

## Deployment & refresh

Production is the serverless shinylive build: KM curves are precomputed into a
~10 MiB SQLite, the app dir is assembled unchanged, exported with
`shinylive::export`, and published to Cloudflare Pages — runbook in
[deploy/DEPLOY.md](deploy/DEPLOY.md). (A legacy shinyapps.io path remains
documented there.)

`deploy/refresh.sh` automates the whole chain daily — trailing-6-month
re-ingest, all layers, rebuild, publish — via Windows Task Scheduler →
`wsl.exe` (register with `deploy/register_refresh_task.ps1`; validate with
`--dry-run`). Every step logs to `logs/refresh-*.log`; any failure writes
`FAILED at <step>`. History: [docs/refresh-postmortem-2026-08-23.md](docs/refresh-postmortem-2026-08-23.md).

## Caveats, briefly

Measures response to *reported* issues, not issue prevalence; some categories
auto-close or never close (*311 Contact Us* inflates the open backlog);
pre-2021 practice differs (the trend layer shows it deliberately); coupling is
an association, not a queueing test. Details: [docs/methods.md](docs/methods.md#caveats).

## Contributing & licence

Session work goes on a `session/YYYY-MM-DD` branch and merges to `main` via PR
(conventional-commit messages). CI runs the full test suite on every push and
PR; run it locally first with `for f in tests/test_*.R; do Rscript "$f"; done`.

Code is [MIT licensed](LICENSE). The 311, equity, and census data remain under
the Open Government Licence – City of Calgary and must carry that attribution
wherever they are republished.

Not affiliated with or endorsed by The City of Calgary.
