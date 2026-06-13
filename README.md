# 311-scorecard

Community-level responsiveness scorecard for City of Calgary 311 service
requests. Answers, with appropriate statistical care: **which communities get
faster service, for which request types, and is the gap systematic?**

Data: [311 Service Requests](https://data.calgary.ca/Services-and-Amenities/311-Service-Requests/iahh-g8bj)
(`iahh-g8bj`, ~2.7M rows, 2016–present, refreshed every 2h). Contains
information licensed under the Open Government Licence – City of Calgary.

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

## Setup (one time)

```r
install.packages(c("here", "RSocrata", "DBI", "RSQLite", "dplyr", "tidyr",
                   "lubridate", "purrr", "survival", "readr"))
```

Register a free Socrata app token (https://evergreen.data.socrata.com/signup)
and add to `~/.Renviron`:

```
YYC_APP_TOKEN=your_token_here
```

Then initialize the repo (per house conventions — new branch per session,
formatted commit messages):

```
cd C:\dev\311-scorecard
git init -b main
git add -A
git commit -m "feat: scaffold 311-scorecard project

- Socrata ingest pipeline (windowed, resumable, upsert on request_id)
- Metric layer with naive + Kaplan-Meier resolution medians
- Development tracker (22 tasks) in docs/
- Column map config pending live-schema verification (run 01 first)"
gh repo create shepherd70/311-scorecard --private --source . --push
git checkout -b session/2026-06-12-schema-verification
```

## Run order

| Step | Script | What it does | Runtime |
|------|--------|--------------|---------|
| 1 | `R/01_discover_schema.R` | Pulls 25 live rows, diffs against `config/column_map.R`, snapshots schema to `docs/`. **Fix the column map if any row reports FALSE.** | seconds |
| 2 | `R/02_ingest_requests.R` | Full windowed ingest → `data/processed/yyc311.sqlite`. Resumable; re-runs only touch the trailing 6-month refresh band. | hours (first run) |
| 3 | `R/03_build_metrics.R` | Builds `scorecard` and `citywide` tables → SQLite + `output/*.csv`. | minutes |

## Project layout

```
config/column_map.R      single source of truth for Socrata field names
R/00_setup.R             packages, token, paths — sourced by every script
R/01..03_*.R             pipeline steps, in run order
R/fn/fn_socrata.R        SoQL URL builder, windowed fetch (Roxygen2)
R/fn/fn_db.R             SQLite schema, upserts, ingest log (Roxygen2)
R/fn/fn_metrics.R        survival frame, KM median, scorecard (Roxygen2)
tests/                   metric- and DB-layer tests (Rscript tests/test_*.R)
data/processed/          yyc311.sqlite (gitignored)
docs/                    tracker HTML + state JSON, schema snapshot
output/                  scorecard CSVs (gitignored)
shiny/                   dashboard (Draft 2 — see tracker tasks 14–16)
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
| `backlog_gap` (derived) | KM median − naive median; large ⇒ chronic backlog |

## Known caveats to carry into any write-up

- Request *reporting* propensity varies by community; this measures the
  City's response to reported issues, not underlying issue prevalence.
- Some categories auto-close or close administratively (tracker task 9
  defines exclusions before headline claims).
- Pre-2021 operational practice may differ; default analysis window is the
  last 3 full years (`ANALYSIS_FROM` in `03_build_metrics.R`).
- Attribution required on anything published; no implied City endorsement.
