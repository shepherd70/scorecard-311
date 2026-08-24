# Methods, data dictionary, and caveats

Reference for how Calgary 311 Response Times measures resolution time. The
README covers what the project is and how to run it; this document is the
detail behind the numbers. Findings narrative: [scorecard-311-data-story.md](scorecard-311-data-story.md).

## Measurement choices

1. **Right-censoring.** Open requests have no closed date, so a naive "median
   of closed requests" is biased optimistic wherever backlogs exist. The metric
   layer reports the naive median *and* a Kaplan–Meier median (open requests
   censored at the data snapshot) side by side. Their divergence
   (`backlog_gap`) flags chronic-backlog cells.
2. **Within-category comparison only.** A pothole and a tax inquiry carry
   different implicit SLAs. Community rankings are percentile ranks *within*
   `service_name`, never across categories.
3. **Minimum cell size.** Category × community cells under n = 30 are reported
   but not ranked.
4. **Uncertainty on the rank.** The KM median carries 95% confidence bounds
   (`km_lcl`/`km_ucl`) and a `distinguishable_from_citywide` flag — `TRUE` only
   when the cell's CI excludes the citywide-category median. The rank stays on
   the point estimate; the flag separates real ranks from small-cell noise.
5. **Responsiveness-only scope.** Account/tax inquiries, feedback, program
   applications, multi-year capital works, and dead/renamed stubs measure
   something other than "how fast a reported problem gets fixed" and are
   excluded. Classification is by request *type* (name-based,
   `config/service_classes.R`), never by resolution time; ambiguous names stay
   in scope. `03_build_metrics.R` writes `output/service_classification.csv` as
   the audit record. In the 2023→ frame this keeps ~79% of requests.
6. **Seasonal services measured in-season.** Snow/ice categories receive ~zero
   requests outside winter; the rare off-season ones close 2–4× faster and are
   operationally unrepresentative. Categories whose requests are ≥85% winter
   (Nov–Mar) — the six Calgary snow/ice categories, with a clean gap to the
   next category at 0.79 — are scored on their active season only. The flag is
   by request *timing*, not resolution time, so it cannot be circular with the
   metric it feeds. Policy in `config/seasonal.R`; audit record in
   `output/seasonality.csv`; every scorecard row carries `season_scope`.
7. **Equity association is tested, with stated coverage.** Within-category
   percentile ranks are correlated against the Calgary Equity Index
   (`xeek-u7v8`, 2021): pooled association plus the distribution of
   per-category correlations. Communities without a 2021 score
   (new-growth/industrial) drop out. Current read (2023→ frame): pooled
   Spearman ρ ≈ 0 (p ≈ 0.9), per-category ρ split ~53/47 around zero — no
   systematic citywide association. Per-category detail:
   `output/equity_association_by_category.csv`.
8. **Demand normalized per household.** Raw volume mostly tracks community
   size. `06_ingest_households.R` joins 2021 federal-census household counts
   (`msjx-5ygv`) and computes annualized requests per 1,000 households — a
   context layer, separate from the resolution-time tables. Rates on a
   <500-household 2021 base are flagged low-confidence; post-2021 communities
   are absent.

## Extended-analysis layers (steps 7–10)

The core tables are cross-sectional — one censoring-aware median per
category×community over the 2023→ frame. Four layers add what a snapshot
can't show:

1. **Over time** (`07_trends.R`). Per-category KM median by request-year cohort
   (2016→), censored at the snapshot so immature recent cohorts read NA rather
   than falsely fast. Of 220 trend-summarised categories: 41 worsening / 142
   flat / 37 improving. Largest degradation: *Roads – Signs – Missing –
   Damaged*, ~8 days (2016) → ~156 (2025), +18 days/yr; potholes and
   road-marking signs improved sharply.
2. **Demand–responsiveness coupling** (`08_demand_coupling.R`). Within
   category, monthly inflow vs that cohort's KM median. Pooled Spearman
   ρ ≈ +0.10 (p ≈ 2e-9); 66% of 106 tested categories positive — a modest
   slows-under-load signal, concentrated in weather-driven services. An
   association, not a causal queueing test (see caveats).
3. **Open-backlog aging** (`09_backlog_aging.R`). Ages every currently-open
   responsiveness request: bucketed distribution, per-category summary,
   oldest-open leaderboard. Snapshot at 2026-06: ~68k open, median age ~697
   days, ~48% open over two years.
4. **Spatial hot-spots** (`10_spatial.R`). Global Moran's I = 0.144 (z = 4.3)
   on the within-category slowness rank — slowness clusters — and 48 of 78
   categories cluster significantly. The slow (Getis–Ord Gi\*) cluster is
   affluent inner-city / Elbow-river communities, not low-equity ones: the
   geography of slowness is operational, not socioeconomic, which is consistent
   with the null equity association. Moran's I / Gi\* are hand-rolled in base R
   (no `sf`/`spdep`).

## Data dictionary

Verify against `docs/schema_snapshot.txt` after running `R/01_discover_schema.R`.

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
| `km_lcl` / `km_ucl` (derived) | 95% CI on the KM median; NA when a bound is unreached |
| `backlog_gap` (derived) | KM median − naive median; large ⇒ chronic backlog |
| `distinguishable_from_citywide` (derived) | TRUE when the cell's KM-median CI excludes the citywide-category median |
| `season_scope` (derived) | `winter-only` (snow/ice, scored Nov–Mar) or `all-year` |

Per-household demand lives in `community_households` (`comm_code`, `comm_name`,
`households`, `avg_hh_size`, `n_requests`, `req_per_1k_hh_yr`,
`reliable_base`); `reliable_base = FALSE` flags 2021 bases too small or stale
to trust.

## Caveats

- Reporting propensity varies by community: this measures the City's response
  to *reported* issues, not underlying issue prevalence. The per-household
  layer quantifies volume but on a 2021 census base — it overstates communities
  that grew since, and is flagged or absent there.
- Some categories auto-close or close administratively. ***311 Contact Us*** is
  a catch-all contact channel that is opened but rarely closed (26k open, ~98%
  over a year — ~39% of the open backlog). It passes the name-based classifier
  as `responsiveness` and currently inflates the backlog and trend/coupling
  layers; candidate for reclassification to informational/feedback.
- Pre-2021 operational practice may differ. The cross-sectional tables use the
  last 3 full years (`ANALYSIS_FROM` in `03_build_metrics.R`); the trend layer
  spans 2016→ to show that change rather than hide it.
- The demand-coupling result is an association: a slow category's recent months
  carry more censoring than older ones, which can bias coupling negative when
  load trends up. Read per-category rhos, not just the pool.
- Spatial clustering uses request-point centroids and a k-NN weight graph (k is
  a modelling choice). Read it together with the equity overlay, not against it.
- Attribution required on anything published; no implied City endorsement.
