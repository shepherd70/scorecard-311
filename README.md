# scorecard-311

**Calgary 311 Response Times** — community-level measurement of how long City
of Calgary 311 service requests take to close. Answers, with appropriate
statistical care: **which communities get faster service, for which request
types, and is the gap systematic?**

Descriptive measurement, not a rating: nothing here is scored against a target
or rolled into an index — the dashboard reports censoring-aware resolution-time
estimates and ranks, and leaves judgment to the reader. ("Scorecard" survives
in the repo, table, and file names for historical reasons.)

Data: [311 Service Requests](https://data.calgary.ca/Services-and-Amenities/311-Service-Requests/iahh-g8bj)
(`iahh-g8bj`). The full portal table holds **~7.33M rows** (7,331,358 verified
live 2026-06-14), but this project ingests only requests from **2016-01-01
onward** (`INGEST_START_DATE`), which is **~5.31M rows** (5,311,348; the
remaining ~2.02M are pre-2016 and intentionally excluded). The ingested total
ties out exactly to the portal's `requested_date >= 2016-01-01` count and grows
with each 2h refresh. Contains information licensed under the Open Government
Licence – City of Calgary.

## Why this isn't just another 311 dashboard

The City's own dashboards report request *volumes*. This project measures
**resolution time** — and does it honestly:

1. **Right-censoring.** Open requests have no closed date. Naive
   "median of closed requests" is biased optimistic wherever backlogs exist —
   precisely the places worth finding. The metric layer reports the naive
   median *and* a Kaplan–Meier median (open requests censored at the data
   snapshot) side by side. Their divergence (`backlog_gap`) is itself a
   finding: it flags chronic-backlog cells.
2. **Within-category comparison only.** A pothole and a tax inquiry carry
   different implicit SLAs. All community rankings are percentile ranks
   *within* `service_name`, never across categories.
3. **Minimum cell size.** Category × community cells under n = 30 are
   reported but not scored.
4. **Uncertainty on the rank.** The KM median is reported with its 95%
   confidence bounds (`km_lcl`/`km_ucl`), and each cell carries a
   `distinguishable_from_citywide` flag — `TRUE` only when the cell's CI
   excludes the citywide-category median. The percentile rank stays on the
   point estimate; the flag tells a reader which ranks are real versus noise
   at small cell sizes.
5. **Responsiveness-only scope.** Not every `service_name` is a field-service
   response. Account/tax *inquiries*, *feedback*/compliments, program
   *applications*, multi-year *capital* works (e.g. new traffic signals), and
   dead/renamed stubs measure something other than "how fast a reported problem
   gets fixed," so they are excluded from scoring. The classification is by
   request *type* (name-based, in `config/service_classes.R`), never by
   resolution time, and is deliberately conservative — ambiguous names stay in
   scope. `03_build_metrics.R` writes `output/service_classification.csv` as an
   auditable record of every category → class and whether it was excluded. In
   the 2023→ frame this keeps ~79% of requests (the responsiveness class).
6. **Seasonal services measured in-season.** Snow/ice field services receive
   ~zero requests outside winter; the rare off-season ones are operationally
   unrepresentative and close 2–4× faster, biasing the in-season number
   optimistic and making community comparisons unlike-for-unlike (a community
   whose few requests happened to land off-season looks artificially fast).
   Categories whose requests are ≥85% winter (Nov–Mar) — exactly the six Calgary
   snow/ice categories, detected data-drivenly with a clean gap to the next
   category at 0.79 — are scored on their **active season only**. The flag is by
   request *timing*, never resolution time (so it cannot be circular with the
   metric it feeds), and `03_build_metrics.R` writes `output/seasonality.csv` as
   an auditable record. Every scorecard/citywide row carries a `season_scope` of
   `winter-only` or `all-year`. Policy in `config/seasonal.R`.
7. **Equity overlay, tested not asserted.** The headline question — *is the gap
   systematic?* — is answered against the City's official Calgary Equity Index
   (`xeek-u7v8`, 5-domain weighted score), joined to communities and correlated
   with each cell's within-category percentile rank. The test reports a pooled
   association plus the distribution of per-category correlations, with explicit
   coverage (equity currency 2021; new-growth/industrial communities without a
   score drop out). **Current read (2023→ frame): no systematic citywide
   association** — pooled Spearman ρ ≈ 0 (p ≈ 0.9), per-category ρ split ~53/47
   around zero — i.e. within request type, lower-equity communities are *not*
   systematically slower. A handful of categories show signals in either
   direction (see `output/equity_association_by_category.csv`), but they do not
   aggregate to a structural gap.
8. **Demand normalized per household.** Raw request volume mostly tracks
   community *size*. To make it comparable, `06_ingest_households.R` joins the
   City's 2021 federal-census household counts (`msjx-5ygv`) and computes
   annualized responsiveness requests per 1,000 households per community — a
   demand/intensity context layer (the resolution-time scorecard is unchanged).
   Because a 2021 base is a stale denominator for communities that grew since,
   the rate is flagged low-confidence below 500 households (new-growth areas,
   e.g. Pine Creek's implied ~17 requests/household/yr) and absent for post-2021
   communities — the same coverage limit as the equity overlay. Surfaced in the
   dashboard's community view.

## Extended analysis (time, load, space, live backlog)

The scorecard above is **cross-sectional** — one censoring-aware median per
category×community over the 2023→ frame. Four further layers (run-order steps
7–10) add the dimensions a single snapshot can't show. Full write-up and figures
in `docs/scorecard-311-data-story.md`.

1. **Responsiveness over time** (`07_trends.R`). Per-category KM median by
   request-year cohort (2016→), censored at the snapshot so immature recent
   cohorts honestly read NA rather than falsely-fast. Of 220 trend-summarised
   categories: **41 worsening / 142 flat / 37 improving**. The headline sign
   backlog (*Roads – Signs – Missing – Damaged*) degraded from ~8 days (2016)
   to ~156 (2025), **+18 days/yr**; potholes and traffic/road-marking signs
   improved sharply. Comparisons stay within category; pre-2021 practice differs
   (the trend shows that change rather than hiding it).
2. **Demand–responsiveness coupling** (`08_demand_coupling.R`). Does the City
   slow when busy? Within category, monthly inflow vs that cohort's KM median.
   Pooled Spearman **ρ ≈ +0.10 (p ≈ 2e-9)**, with **66% of 106 tested categories
   positive** — a modest but real "slows under load," concentrated in
   weather-driven services (catch basins, valves, snow/ice on sidewalk). An
   association, not a causal queueing test (see the module's censoring caveat).
3. **Open-backlog aging** (`09_backlog_aging.R`). What is open *right now* and how
   old. **~68k open responsiveness requests, median age ~697 days, ~48% open over
   two years**; the oldest single request has been open ~8.8 years. This is the
   live backlog the close-time view can't see — and it flags *311 Contact Us*
   (26k open, ~98% over a year) as a non-closing contact channel that inflates
   the total (see caveats).
4. **Spatial hot-spots** (`10_spatial.R`). Does slowness cluster geographically?
   Global **Moran's I = 0.144 (z = 4.3, p ≈ 2e-5)** on the within-category
   slowness rank — **it clusters** — and 48 of 78 categories cluster
   significantly. Crucially the slow (Getis–Ord Gi\* hot) cluster is **affluent
   inner-city / Elbow-river communities** (Elbow Park, Mission, Roxboro), **not**
   low-equity ones. That is *why* the equity overlay finds no gap: the geography
   of slowness is **operational, not socioeconomic**. Hand-rolled Moran's I / Gi\*
   in base R — no `sf`/`spdep`.

All four are also surfaced as **dashboard tabs** — an *Extended analysis* menu in
the Shiny app (Over time · Demand vs. load · Open backlog · Spatial hot-spots),
reading the same precomputed tables.

## Setup (one time)

Clone the repo, then restore the pinned package versions with `renv`. Opening R
in the project root auto-bootstraps `renv` (via `renv/activate.R`); then:

```r
renv::restore()   # installs the exact package versions recorded in renv.lock
```

Register a free Socrata app token (https://evergreen.data.socrata.com/signup)
and add to `~/.Renviron`:

```
YYC_APP_TOKEN=your_token_here
```

Restart R so the token is picked up, then follow the run order below. Per house
conventions, do session work on a `session/YYYY-MM-DD` branch and merge to `main`
via PR (see PLAN.md working agreements).

## Run order

| Step | Script | What it does | Runtime |
|------|--------|--------------|---------|
| 1 | `R/01_discover_schema.R` | Pulls 25 live rows, diffs against `config/column_map.R`, snapshots schema to `docs/`. **Fix the column map if any row reports FALSE.** | seconds |
| 2 | `R/02_ingest_requests.R` | Full windowed ingest → `data/processed/yyc311.sqlite`. Resumable; re-runs only touch the trailing 6-month refresh band. | hours (first run) |
| 3 | `R/03_build_metrics.R` | Classifies request types and excludes non-responsiveness categories (`config/service_classes.R`), restricts winter-only services (snow/ice) to their active season (`config/seasonal.R`), then builds `scorecard`, `citywide`, `service_class`, and `seasonality` tables → SQLite + `output/*.csv` (incl. `service_classification.csv`, `seasonality.csv`). | minutes |
| 4 | `R/04_ingest_equity.R` | Pulls the Calgary Equity Index, builds a community → equity-score crosswalk (`equity_index` table) → SQLite + `output/equity_index.csv`. | seconds |
| 5 | `R/05_equity_analysis.R` | Tests whether within-category responsiveness is systematically associated with community equity → `equity_association` table + `output/equity_association_by_category.csv`. | seconds |
| 6 | `R/06_ingest_households.R` | Pulls 2021 census household counts (`msjx-5ygv`) and normalizes 311 volume to annualized requests per 1,000 households per community (`community_households` table), flagging low-confidence rates on stale/small 2021 bases → SQLite + `output/community_households.csv`. | seconds |
| 7 | `R/07_trends.R` | **Responsiveness over time.** Per-category Kaplan–Meier resolution-time trend by request-year cohort over the full 2016→ history (`temporal_trends`), a Theil–Sen days/yr direction summary (`temporal_trend_summary`), and pooled + mix-robust citywide series (`temporal_overall`) → SQLite + `output/*.csv`. | minutes |
| 8 | `R/08_demand_coupling.R` | **Demand–responsiveness coupling.** Within each category, monthly request inflow vs that cohort's KM median; per-category Spearman + pooled read on within-category percentiles (`demand_coupling`, `demand_coupling_monthly`) → SQLite + `output/*.csv`. | minute |
| 9 | `R/09_backlog_aging.R` | **Open-backlog aging.** Ages every currently-open responsiveness request at the snapshot: bucketed distribution (`backlog_distribution`), per-category summary (`backlog_aging`), oldest-open leaderboard (`backlog_oldest`) → SQLite + `output/*.csv`. | seconds |
| 10 | `R/10_spatial.R` | **Spatial hot-spots.** Community centroids + k-NN Moran's I on the within-category slowness rank (`spatial_overall`), Getis–Ord Gi\* hot/cold spots (`spatial_communities`), per-category Moran's I (`spatial_autocorr`) → SQLite + `output/*.csv` (+ a base-graphics map). Needs the scorecard from step 3. | minutes |

> Steps 7–10 are the **extended-analysis** layers (tracker tasks 23–26): they read
> the request store / scorecard built by steps 2–3 and add the time, load, space,
> and live-backlog dimensions the cross-sectional scorecard lacks. The daily
> refresh (`deploy/refresh.sh`) runs them after step 3. See **Extended analysis**
> above and `docs/scorecard-311-data-story.md` for the findings.

## Project layout

```
config/column_map.R      single source of truth for Socrata field names
config/service_classes.R request-type classifier + exclusion policy
config/seasonal.R        winter-only seasonal detection + active-season restriction
app.R                    shinyapps.io entrypoint (bundles shiny/ + shared code)
deploy/                  build_deploy_db.R, deploy.R, DEPLOY.md (publish runbook),
                         refresh.sh + register_refresh_task.ps1 (scheduled refresh)
R/00_setup.R             packages, token, paths — sourced by every script
R/01..06_*.R             core pipeline (ingest → scorecard → equity → households)
R/07..10_*.R             extended analysis (trends, coupling, backlog, spatial)
R/fn/fn_socrata.R        SoQL URL builder, windowed fetch (Roxygen2)
R/fn/fn_db.R             SQLite schema, upserts, ingest log (Roxygen2)
R/fn/fn_metrics.R        survival frame, KM median, scorecard (Roxygen2)
R/fn/fn_equity.R         equity fetch, community crosswalk, association (Roxygen2)
R/fn/fn_households.R     household fetch, demand-per-household normalization (Roxygen2)
R/fn/fn_trends.R         KM resolution-time trend by year cohort + Theil–Sen (Roxygen2)
R/fn/fn_demand_coupling.R monthly inflow vs cohort resolution-time coupling (Roxygen2)
R/fn/fn_backlog.R        open-backlog age distribution / summary / leaderboard (Roxygen2)
R/fn/fn_spatial.R        community centroids, kNN weights, Moran's I, Getis–Ord Gi* (Roxygen2)
tests/                   metric/DB/classify/seasonal/equity/households + trends/
                         coupling/backlog/spatial tests (Rscript tests/test_*.R)
data/processed/          yyc311.sqlite (gitignored)
docs/                    tracker HTML + state JSON, schema snapshot
output/                  scorecard CSVs (gitignored)
shiny/                   dashboard: scorecard + extended-analysis tabs (tasks 14-16, 27)
shiny/modules/           mod_citywide_ranking, _community_detail, _trends,
                         _coupling, _backlog, _spatial
```

## Data dictionary (internal names)

Verify against `docs/schema_snapshot.txt` after running step 1.

| Column | Meaning |
|--------|---------|
| `request_id` | Unique service request ID (primary key) |
| `requested_date` | Request created (ISO-8601 text) |
| `closed_date` | Request closed; NA while open |
| `status` | Status description; terminal values listed in `CLOSED_STATUSES` |
| `service_name` | Request category — the comparison stratum |
| `agency` | Responsible business unit |
| `comm_code` / `comm_name` | Community of the request |
| `t_days` (derived) | Days to closure (event=1) or censoring (event=0) |
| `km_lcl` / `km_ucl` (derived) | 95% confidence bounds on the KM median; NA when a bound is unreached |
| `backlog_gap` (derived) | KM median − naive median; large ⇒ chronic backlog |
| `distinguishable_from_citywide` (derived) | TRUE when a cell's KM-median CI excludes the citywide-category median |
| `season_scope` (derived) | `winter-only` for in-season snow/ice categories (scored Nov–Mar), `all-year` otherwise |

The per-household demand layer lives in its own `community_households` table
(`comm_code`, `comm_name`, `households`, `avg_hh_size`, `n_requests`,
`req_per_1k_hh_yr`, `reliable_base`): `req_per_1k_hh_yr` is annualized
responsiveness requests per 1,000 households, and `reliable_base = FALSE` flags
communities whose 2021 household base is too small/stale to trust.

## Publishing the dashboard

The Shiny dashboard deploys to [shinyapps.io](https://www.shinyapps.io). The full
store is too large to bundle, so `deploy/build_deploy_db.R` writes a slim
`yyc311_deploy.sqlite` (the precomputed tables plus only the scored-cell request
rows the on-demand KM curves need, ~188 MB); `global.R` prefers it when present
and reads the censoring snapshot from its `meta` table. `deploy/deploy.R` bundles
an explicit allow-list (`app.R`, the `config/` + `R/fn/fn_metrics.R` it sources,
`shiny/`, and the slim DB) — never the full store — and pushes via `rsconnect`.

One-time: create a shinyapps.io account and run `rsconnect::setAccountInfo()` with
your token. Then, from the project root:

```sh
Rscript deploy/build_deploy_db.R   # rebuild the slim DB
Rscript deploy/deploy.R            # bundle + push
```

Full steps and limits in `deploy/DEPLOY.md`. The **Open Government Licence – City
of Calgary** attribution is shown in the app footer (required on anything
published).

## Scheduled refresh

`deploy/refresh.sh` (WSL/Linux) re-ingests the trailing 6-month band (the ingest
is resumable), rebuilds the downstream layers — metrics → equity test → household
demand → trends → coupling → backlog → spatial — then rebuilds the serverless
shinylive bundle and publishes it to Cloudflare Pages, logging every step to
`logs/refresh-<timestamp>.log`. Any failure writes `FAILED at <step>` to the log
via an EXIT trap; `Refresh complete OK` appears only after a successful publish.
(The original PowerShell version never completed a scheduled run — see
`docs/refresh-postmortem-2026-08-23.md`.)

It runs under Windows Task Scheduler through `wsl.exe` (daily at 03:00 by
default, catching up on wake if the machine was asleep). Register from Windows
PowerShell:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File deploy/register_refresh_task.ps1
```

Validate the orchestration without hitting the portal via
`deploy/refresh.sh --dry-run`. Change cadence with `-Time`, or remove the task
with `Unregister-ScheduledTask -TaskName "Calgary311 Scorecard Refresh"`.
Requires in WSL: R with the project renv, Node (for `npx wrangler`), a one-time
`npx wrangler login`, and `YYC_APP_TOKEN` in `~/.Renviron`. The equity index
(2021, static) is not auto-refreshed.

## Known caveats to carry into any write-up

- Request *reporting* propensity varies by community; this measures the
  City's response to reported issues, not underlying issue prevalence. The
  per-household demand layer (`06_ingest_households.R`) quantifies that volume
  per 1,000 households but uses a 2021 census base, so it over-states
  communities that grew since 2021 and is flagged low-confidence (or absent)
  there; it is context, not part of the resolution-time scorecard.
- Some categories auto-close or close administratively (tracker task 9
  defines exclusions before headline claims). The open-backlog layer
  (`09_backlog_aging.R`) surfaced a related case: ***311 Contact Us*** is a
  catch-all contact channel that is opened but rarely closed (26k open, ~98%
  over a year — ~39% of the whole open backlog). It passes the conservative
  name-based classifier as `responsiveness`, so it currently inflates the
  backlog and appears in the trend/coupling layers; treat it as a candidate for
  the task-9 exclusion policy (→ informational/feedback) rather than a genuine
  field-response backlog.
- Pre-2021 operational practice may differ; the cross-sectional scorecard uses
  the last 3 full years (`ANALYSIS_FROM` in `03_build_metrics.R`), while the
  trend layer (`07_trends.R`) deliberately spans 2016→ to *show* that change.
- The demand–coupling result (`08_demand_coupling.R`) is an association, not a
  causal queueing test: a slow category's most-recent eligible months still
  carry more censoring than its older ones, which can bias coupling negative if
  load also trended up. Read per-category rhos, not just the pool.
- Spatial clustering (`10_spatial.R`) is computed on centroids (mean of request
  points) with a k-NN weight graph (k is a modelling choice). The finding —
  slowness clusters geographically but **not** along equity lines — should be
  read together with the equity overlay, not as a contradiction of it.
- Attribution required on anything published; no implied City endorsement.
