# =============================================================================
# PROJECT      : scorecard-311
# SCRIPT       : fn_demand_coupling.R
# AUTHOR       : Travis Shepherd
# DATE         : 2026-06-20
# DESCRIPTION  : Demand-responsiveness coupling layer (tracker task 24). Asks a
#                question no standard 311 dashboard does: within a category, when
#                monthly request INFLOW surges, does that month's cohort take
#                LONGER to resolve? I.e. does the City slow down under load?
# LOGIC        : Per service_name x month: inflow (requests opened) and the
#                cohort's Kaplan-Meier median resolution time (censored at the
#                snapshot). Then, within each category, the Spearman correlation
#                between inflow and KM median -- positive = busier months resolve
#                slower. Pooled across categories on WITHIN-CATEGORY percentiles
#                (the same normalise-then-pool trick the equity test uses, since
#                categories sit at very different volume/speed levels).
# GUARDS       : (1) immaturity -- months within min_followup_days of the
#                snapshot are dropped (too little follow-up for a stable KM);
#                (2) thin cohorts -- a KM median needs >= min_events closures.
# CAVEAT       : This is an association, not a causal queueing test. A slow
#                category's most-recent eligible months still carry more
#                censoring than its older ones, which can bias coupling negative
#                if load also trended up; read per-category rhos, not just the
#                pool. Mirrors the honest-caveats stance of the equity overlay.
# DEPENDENCIES : dplyr, lubridate, stats (cor.test, lm); km_median_ci (fn_metrics)
# NOTE         : Roxygen @export tags are forward-looking for the planned
#                yyc.open package; these functions are source()d, not installed.
# =============================================================================

#' Monthly inflow and cohort resolution time per category
#'
#' For each service_name x calendar month of requested_date, computes the inflow
#' (cohort size), closures, share still open, and the Kaplan-Meier median
#' resolution time of that month's cohort (censored at the snapshot). Months
#' with less than min_followup_days of follow-up before the snapshot are dropped
#' (immature); KM medians are withheld (NA) where a cohort has fewer than
#' min_events closures.
#'
#' @param surv_df Tibble from prep_survival_frame() (needs requested_dt, t_days,
#'   event, service_name).
#' @param snapshot POSIXct/Date scalar. Censoring/observation time.
#' @param min_events Integer. Minimum closures for a cohort KM median. Default 20.
#' @param min_followup_days Integer. Minimum days from month start to snapshot
#'   for the month to be eligible. Default 90.
#' @return Tibble: service_name, cohort_month (YYYY-MM), inflow, n_closed,
#'   pct_open, km_median_days, followup_days.
#' @export
build_monthly_load <- function(surv_df, snapshot,
                               min_events = 20L, min_followup_days = 90L) {
  snap_date <- as.Date(snapshot)
  surv_df |>
    dplyr::filter(!is.na(service_name), !is.na(requested_dt)) |>
    dplyr::mutate(cohort_month = format(requested_dt, "%Y-%m")) |>
    tidyr::nest(.by = c(service_name, cohort_month)) |>
    dplyr::mutate(
      metrics = purrr::map(data, function(d) {
        n      <- nrow(d)
        closed <- d$t_days[d$event == 1L]
        km     <- if (sum(d$event) >= min_events) km_median(d$t_days, d$event)
                  else NA_real_
        dplyr::tibble(inflow = n, n_closed = length(closed),
                      pct_open = 1 - length(closed) / n, km_median_days = km)
      })
    ) |>
    dplyr::select(-data) |>
    tidyr::unnest(metrics) |>
    dplyr::mutate(
      followup_days = as.numeric(snap_date - as.Date(paste0(cohort_month, "-01")))
    ) |>
    dplyr::filter(followup_days >= min_followup_days) |>
    dplyr::arrange(service_name, cohort_month)
}

#' Test demand-responsiveness coupling
#'
#' Within each category (>= min_periods eligible months with an estimable KM
#' median), the Spearman correlation between monthly inflow and KM median
#' resolution time. Positive rho => busier months resolve slower. A pooled
#' read is computed on within-category percentile ranks of inflow and KM median,
#' so categories at different volume/speed levels combine on a common scale.
#'
#' @param monthly Tibble from build_monthly_load().
#' @param min_periods Integer. Minimum eligible months per category. Default 18.
#' @return List: monthly (input + within-category percentiles), pooled (one-row),
#'   per_category (per service_name rho/p), coverage (list).
#' @export
test_load_coupling <- function(monthly, min_periods = 18L) {
  valid <- monthly |> dplyr::filter(!is.na(km_median_days))

  scored <- valid |>
    dplyr::mutate(
      inflow_pctile = dplyr::percent_rank(inflow),
      km_pctile     = dplyr::percent_rank(km_median_days),
      .by = service_name
    )

  per_category <- valid |>
    dplyr::group_by(service_name) |>
    dplyr::filter(dplyr::n() >= min_periods) |>
    dplyr::summarise(
      n_months     = dplyr::n(),
      median_inflow = stats::median(inflow),
      median_km    = stats::median(km_median_days),
      rho          = suppressWarnings(
        stats::cor(inflow, km_median_days, method = "spearman")),
      p_value      = suppressWarnings(
        stats::cor.test(inflow, km_median_days, method = "spearman")$p.value),
      .groups = "drop"
    ) |>
    dplyr::filter(!is.na(rho)) |>
    dplyr::arrange(dplyr::desc(rho))

  pooled_df <- scored |>
    dplyr::semi_join(per_category, by = "service_name")
  sp  <- suppressWarnings(
    stats::cor.test(pooled_df$inflow_pctile, pooled_df$km_pctile, method = "spearman"))
  fit <- stats::lm(km_pctile ~ inflow_pctile, data = pooled_df)
  cf  <- summary(fit)$coefficients
  pooled <- dplyr::tibble(
    n_cells      = nrow(pooled_df),
    n_categories = nrow(per_category),
    spearman_rho = unname(sp$estimate),
    spearman_p   = sp$p.value,
    lm_slope     = cf["inflow_pctile", "Estimate"],
    lm_slope_p   = cf["inflow_pctile", "Pr(>|t|)"]
  )

  coverage <- list(
    eligible_months  = nrow(valid),
    categories_tested = nrow(per_category),
    months_total     = nrow(monthly)
  )

  list(monthly = scored, pooled = pooled,
       per_category = per_category, coverage = coverage)
}
