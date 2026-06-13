# scorecard-311 — Re-audit (2026-06-13)

Dimensions run: **core** (correctness; security & provenance; maintainability &
dependencies) plus **R conventions**, **statistical validity** (Kaplan–Meier
over right-censored resolution times), and **citation/claims integrity**
(quantitative figures in README / config). Financial-data and
regulatory-defensibility dimensions not run — civic open-data, no money, no
regulatory submission.

This is a **re-audit** of the post-fix state on `session/2026-06-13-audit-fixes`.
The prior audit (`docs/scorecard-311-audit-2026-06.md`) is the baseline; the nine
commits since it map almost 1:1 onto its findings.

**Overall health: very good.** Every Major and Minor from the prior audit is
resolved (verified below), both test suites pass (metric-layer + DB-layer), renv
reports a consistent state, raw data / SQLite / `.Renviron` are git-ignored, and
the injection scan is effectively clean (3 hits, all false positives). The new
KM-median CI work (`km_median_ci`, `distinguishable_from_citywide`) is correct
and honestly documented. What remains is minor polish, not load-bearing.

## Verified resolved (prior-audit findings)

- **Row-count contradiction** → README + ingest header now state ~7.3M (was the
  stale ~2.7M). *(See M1 below — the figure still doesn't tie out exactly.)*
- **Missing `renv.lock`** → `renv::init()` done; `renv.lock` committed,
  `renv::status()` clean.
- **Rankings carried no uncertainty** → `km_median_ci()` added; `build_scorecard`
  surfaces `km_lcl`/`km_ucl`; `rank_within_service` adds
  `distinguishable_from_citywide`. `fn_metrics.R:90-98,172-191`.
- **Silent negative-time drop** → now counted + `message()`d. `fn_metrics.R:69-73`.
- **Open-summary exclusion mismatch** → ingest summary now excludes
  `CLOSED_STATUSES` + `EXCLUDE_STATUSES`, matching `prep_survival_frame`.
  `02_ingest_requests.R:56-60`.
- **Dead `DATASET_311_CURR`** → removed. **Naming** → standardized to
  `scorecard-311`. **PLAN.md drift** → marked superseded. **`@export` stubs** →
  noted as forward-looking in headers. **Provenance** → commits after the audit
  use the real `134653832+shepherd70@…` GitHub ID.

## Critical
None.

## Major
None.

## Minor

- `config/column_map.R:39-41` vs `README.md` / `02_ingest_requests.R:7` — **the
  corrected row count still doesn't tie out.** The itemized status counts sum to
  **7,139,611 (~7.14M)** but the prose now says **~7.3M**. If ~7.3M is the live
  total, ~160k rows fall outside the five listed statuses (null/other) — plausible
  and fine, but unstated. Fix: either note the ~160k uncategorized remainder, or
  quote ~7.1M to match the itemized counts. (Live total unverified — see below.)
- `R/fn/fn_db.R:84-86` — `map_columns` coerces the three date columns with
  `format(lubridate::as_datetime(.x), …)`; an **unparseable timestamp becomes `NA`
  silently** (only *missing columns* warn, `:73-76`). This is the same
  silent-drop class the prior audit fixed in the metric layer. Low impact (Socrata
  timestamps are uniform), but a malformed value would vanish without a count.
  Fix: count and warn on dates that fail to parse.
- `R/fn/fn_socrata.R` header `DEPENDENCIES` lists only "RSocrata, utils" but the
  file also uses **lubridate** (`floor_date`, `%m+%`, `months`) and **dplyr**
  (`tibble`) at `:93-97`. Header-accuracy convention. Fix: add them.
- `R/fn/fn_socrata.R:94-97` — `month_windows` uses unqualified `%m+%` and
  `months()` while the rest of the codebase namespaces (`lubridate::as_datetime`,
  `dplyr::`). It works because `00_setup.R` attaches lubridate, but `months()` can
  resolve to `base::months` outside that context — a hazard for the "package-ready"
  framing in the header note. Fix: qualify (`lubridate::%m+%` via backticks, or
  `clock`/explicit period) for package-readiness.

## Could not verify

- **Live row count / status vocabulary.** Same as the prior pass: the ~7.3M total
  and the five-status table (`config/column_map.R:39-41`) rest on a 2026-06-12
  metadata snapshot, not re-confirmed against the live portal here. Re-confirm both
  together on the next real pull.
- **`distinguishable_from_citywide` is a one-sided comparison** (`fn_metrics.R:185-189`):
  it tests whether a cell's 95% KM-median CI excludes the citywide *point* median,
  ignoring the citywide median's own (small, large-n) uncertainty. Defensible and
  honestly documented — flagged only so a reader doesn't mistake it for a two-sample
  test. Not a defect.
- **Injection scan — 3 hits, all false positives.** `pi_audit.py --root` reported
  2 CRITICAL on `renv/activate.R:642,648` (stock renv bootstrap's curl/wget
  download of renv itself — identical in every renv project, not injected) and 1
  MEDIUM on `docs/scorecard-311-audit-2026-06.md:59` (the prior audit report's own
  word "silently"). `git fsck` clean, working tree clean. No genuine injected
  content, hidden Unicode, or exfil payload.
- **Historical provenance.** The `12345678+shepherd70@…` placeholder ID persists in
  ~7 older commit fields (including the original audit commit). Going-forward commits
  are fixed; rewriting published history isn't warranted. Note only.
