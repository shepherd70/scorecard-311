# scorecard-311 — Audit (2026-06)

Dimensions run: **core** (correctness; security & provenance; maintainability &
dependencies) plus three conditionals — **R conventions** (Triton-style headers
+ Roxygen2), **statistical validity** (the project is a survival/Kaplan–Meier
estimator over right-censored resolution times), and **citation & methods
integrity** (README/PLAN/config carry quantitative claims a reader is meant to
trust). Financial-data and regulatory-defensibility dimensions were *not* run —
this is civic open-data, touches no money, and feeds no regulatory submission.

**Overall health: good.** The pipeline is small, well-commented, and the
statistical core is sound — KM censoring is handled honestly, comparisons are
correctly stratified within `service_name`, both test suites pass, and the
injection scan is clean (0 findings). The issues that matter are not in the
estimator: a **2.7M-vs-7.1M row-count contradiction** between the README and the
status-count comment, a **missing `renv.lock`** that breaks the project's own
stated reproducibility contract, and the absence of **uncertainty on the KM
medians that drive the headline community rankings**. Two correctness items I
initially suspected (an empty-vector `quantile()` crash and a timezone
round-trip shift) were **tested and disproven** — they are recorded under "Could
not verify / cleared" so they aren't re-flagged next pass.

## Critical

None.

## Major

- `README.md:8` vs `config/column_map.R:42-44` — **row-count contradiction.**
  The README states the dataset is "~2.7M rows, 2016–present", but the status
  counts quoted in the column map (dated 2026-06-12) sum to **~7.14M**
  (6,958,249 + 110,737 + 68,580 + 1,942 + 103 = 7,139,611). Both can't be
  current. This also makes the "~125 windows / a few hours" first-run estimate
  in `R/02_ingest_requests.R:16-18` suspect. Fix: re-pull the live row count,
  correct the README figure (likely the stale one), and reconcile the runtime
  estimate.

- (repo root) — **no `renv.lock`.** `PLAN.md:19` sets "renv.lock committed" as a
  Phase-0 exit criterion and `PLAN.md:67` makes per-session reproducibility a
  working agreement, yet there is no lockfile and `README.md:30-33` onboards new
  users with a bare `install.packages(...)` instead. Package versions are
  therefore unpinned — `survival`/`dplyr`/`RSocrata` behaviour can drift and the
  metrics are not reproducibly rebuildable. Fix: `renv::init()` + commit
  `renv.lock`, and update the README setup block to `renv::restore()`.

- `R/fn/fn_metrics.R:124-130` (`rank_within_service`) — **headline rankings carry
  no uncertainty.** `km_pctile` ranks communities on the *point* KM median with
  no confidence interval, while cells qualify at only `n >= 30`
  (`R/03_build_metrics.R:40`). A community ranked "slowest" in a category may
  differ from the median by noise. For a project whose stated selling point is
  measuring resolution time "honestly" (`README.md:14`), the equity ranking
  should expose KM-median CIs (available from `survfit`) or flag overlapping
  intervals so a reader doesn't over-read small-cell ranks. Fix: surface the KM
  median CI (e.g. `summary(fit)$table["0.95LCL"/"0.95UCL"]`) and either rank with
  it or mark cells whose CI spans the citywide median.

## Minor

- `R/fn/fn_metrics.R:65` — the final `dplyr::filter(t_days >= 0)` **silently
  drops** rows where `requested_date` is later than the snapshot (future-dated /
  post-snapshot opens). Every other drop in this function prints a count
  (`:50-53`); this one doesn't. Fix: count and `message()` these too, so a
  reader can reconstruct the row accounting.

- `R/02_ingest_requests.R:56-58` — the open/censored summary counts
  `EXCLUDE_STATUSES` ("TO BE DELETED") and `Duplicate (Open)` as "open". It's
  only a console message, but it slightly overstates the open backlog versus
  what the metric layer actually analyses (which excludes "TO BE DELETED" at
  `R/fn/fn_metrics.R:37`). Fix: align the summary's exclusion set with
  `prep_survival_frame`.

- `config/column_map.R:20` — `DATASET_311_CURR <- "arf6-qysm"` is defined but
  never referenced anywhere. Dead config. Fix: remove, or add a comment noting
  the intended future use.

- `README.md:46` / `README.md:55` — setup block says `cd C:\dev\311-scorecard`
  and `gh repo create shepherd70/311-scorecard`, but the repo/dir/Rproj are
  **`scorecard-311`** (and every R-file header banner says `311-scorecard`).
  Pick one canonical name and use it everywhere. Fix: rename to `scorecard-311`
  throughout, or document the alias.

- `README.md:28-57` — the "Setup (one time)" section still walks through
  `git init` / scaffold / first-commit steps that are already done. Stale
  onboarding for a repo that exists. Fix: replace with clone + `renv::restore()`
  + token setup.

- `PLAN.md` — diverges substantially from the implementation: it names
  `R/ingest.R`, `R/clean.R`, `R/qc.R`, `R/metrics.R`, `R/theme.R`, `app/`,
  `data/sla_targets.csv`, and `testthat`, none of which match the actual
  `R/00..03_*.R` + `R/fn/` + plain-`Rscript` test layout; its "Open questions"
  (which portal/dataset) are already answered in `config/column_map.R`. It is
  labelled Draft v0.1, so this is expected drift — but it should be reconciled
  before it's mistaken for current design. Fix: update or mark superseded.

- `R/fn/*.R` Roxygen `@export` tags (e.g. `fn_socrata.R:30`, `fn_db.R:23`,
  `fn_metrics.R:34`) imply a package, but there is no `DESCRIPTION`/`NAMESPACE`
  and the functions are loaded by `source()`. Harmless and forward-looking (the
  headers mention a future `yyc.open` package), but `@export` is currently inert.
  Fix: leave a one-line note that these are package-ready stubs, or drop the tags
  until the package exists.

- **Provenance:** locally-authored commits use
  `12345678+shepherd70@users.noreply.github.com` — a **placeholder GitHub ID**
  (`12345678`) — while the GitHub merge commits use the real
  `134653832+shepherd70@...`. The dummy noreply doesn't bind those commits to the
  actual GitHub identity. Fix: set `git config user.email` to the real
  `134653832+shepherd70@users.noreply.github.com`. (The
  `Co-Authored-By: Claude Fable 5` trailer is expected and fine.)

## Could not verify / cleared

- **Empty-vector `quantile()` crash (cleared).** I suspected a scored cell with
  `n >= 30` but zero closures would crash `build_scorecard` at
  `R/fn/fn_metrics.R:102-103`. Tested on this R install: `quantile(numeric(0),
  0.25, names = FALSE)` returns `NA`, not an error. No crash. Not a finding.

- **Timezone round-trip shift in `map_columns` (cleared).** I suspected
  `lubridate::as_datetime()` at `R/fn/fn_db.R:83` would shift POSIXct timestamps
  from RSocrata by the local UTC offset before re-formatting. Tested with
  `TZ=America/Edmonton`: both POSIXct and character inputs round-trip to the same
  wall-clock string. No shift. Not a finding. (And even if it shifted, `t_days`
  differences cancel equal offsets.)

- **Injection scan.** `pi_audit.py --root` reported 0 findings across all six
  categories. The tracker HTML/JSON and docs contain no agent-directed text,
  hidden Unicode, or shell/exfil payloads.

- **Status vocabulary completeness.** `CLOSED_STATUSES` / `EXCLUDE_STATUSES`
  (`config/column_map.R:46-47`) rest on the full-table status counts quoted in
  the comment; I could not re-confirm those counts against the live portal in
  this pass. If the row-count discrepancy above is resolved by a re-pull,
  re-confirm the status table at the same time.
