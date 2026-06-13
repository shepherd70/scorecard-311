# scorecard-311 — Draft Development Plan

> **Superseded (2026-06-13).** This is the original draft and predates
> implementation; the built pipeline diverged from the file layout and task
> breakdown below (e.g. numbered `R/00..03_*.R` + `R/fn/` modules and
> plain-`Rscript` tests, not `R/clean.R` / `app/` / `data/sla_targets.csv` /
> testthat; the open questions on portal and dataset are answered in
> `config/column_map.R`). See **README.md** for the current structure and run
> order. Retained for historical design context only.

**Status:** Draft v0.1 (2026-06-12)
**Deliverables:** Quarto scorecard report + Shiny explorer
**Data source:** City open-data portal (Socrata/CKAN CSV or API)
**Cadence:** Ad hoc for v1; design so scheduled refresh can be added later

## Goals

Produce a credible, reproducible 311 service-request scorecard: how much comes in, how fast it gets resolved, where SLAs are missed, and how that varies by request type, department, and geography. The Shiny app supports drill-down for questions the static report raises.

## Phase 0 — Setup & data evaluation (~1 session)

- Confirm the specific portal dataset(s): field dictionary, update frequency, historical depth, API rate limits vs. bulk CSV.
- Initialize `renv`; pin core packages (tidyverse, arrow/duckdb, sf, gt, quarto, shiny, bslib).
- Decide storage format: raw CSV snapshots in `data/raw/`, processed Parquet (or DuckDB) in `data/processed/`.
- Document the chosen dataset and any quirks in `data/README.md`.

**Exit criteria:** one full raw snapshot downloaded and documented; `renv.lock` committed.

## Phase 1 — Ingestion & cleaning (~1–2 sessions)

- `R/ingest.R`: download/snapshot from the portal (parameterized by date range), write to `data/raw/` with a dated filename.
- `R/clean.R`: type coercion, deduplication, status normalization, timestamp sanity checks (created ≤ closed, no future dates), canonical request-type and department mappings.
- `R/qc.R`: row counts in vs. out, null rates on key fields, duplicate IDs, % records dropped and why.
- Output: tidy `requests` table in `data/processed/`.

**Exit criteria:** clean dataset rebuilds from raw with one command; QC summary prints with no unexplained losses.

## Phase 2 — Metrics layer (~1 session)

- `R/metrics.R`: pure functions computing the scorecard measures from the tidy table:
  - Volume: requests opened/closed per period, backlog over time.
  - Timeliness: median and p90 days-to-close, by type and department.
  - SLA compliance: % closed within target (targets table in `data/sla_targets.csv` — easy to edit).
  - Quality: reopen rate (if the data supports it), % closed-as-duplicate/invalid.
  - Equity cut: metrics by council district / neighborhood.
- Unit tests (`testthat`) for the metric functions on a small fixture.

**Exit criteria:** metrics reproducible and tested; one function call returns the full scorecard table set.

## Phase 3 — Quarto scorecard (~1–2 sessions)

- `reports/scorecard.qmd`: executive summary, KPI table, trend charts (volume, closure time), SLA heat map by type×department, geographic map, methodology appendix.
- Figures via shared ggplot theme in `R/theme.R`; tables via `gt`.
- Parameterize by reporting period so re-running for a new window is a one-line change.

**Exit criteria:** rendered HTML reads cleanly end-to-end for a real period; reviewed once for stats sanity (right summary measures, uncertainty where appropriate).

## Phase 4 — Shiny explorer (~2 sessions)

- `app/`: bslib-themed app reusing the metrics layer (no duplicated logic):
  - Filters: date range, request type, department, district.
  - Views: KPI cards, trend chart, SLA table, map, request-level detail table.
- Load from processed Parquet/DuckDB for responsiveness; no live portal calls in the app.

**Exit criteria:** app runs locally against processed data; filters and drill-down work; visual style matches the report.

## Phase 5 — Polish & handoff (~1 session)

- README update (usage, refresh procedure), `data/README.md` finalized.
- Decide on deployment if needed (shinyapps.io / Posit Connect / static report only).
- Optional later: scheduled refresh + re-render.

## Working agreements

- Each session on its own `session/YYYY-MM-DD` branch, merged to `main` via PR.
- Conventional-commit style messages (`feat:`, `fix:`, `chore:`, `docs:`).
- Raw data never edited by hand; everything rebuilds from `R/ingest.R` onward.
- Task tracker updated at end of each session.

## Open questions

1. Which city/portal and which dataset ID?
2. Are official SLA targets published, or do we define provisional ones?
3. Historical window for v1 (1 year? 3 years?)
4. Does the portal include reopen/duplicate flags, or do we infer them?
