# =============================================================================
# PROJECT      : scorecard-311
# SCRIPT       : fn_trends.R
# AUTHOR       : Travis Shepherd
# DATE         : 2026-06-20
# DESCRIPTION  : Temporal-trend layer (tracker task 23). Turns the cross-sectional
#                scorecard into a time series: per service_name, the Kaplan-Meier
#                median resolution time for each REQUEST-YEAR COHORT (requests
#                grouped by the year they came in), censored at the data snapshot.
# LOGIC        : Cohorting by requested-date year keeps the censoring honest --
#                a 2016 cohort is essentially fully resolved while a 2026 cohort
#                has only a few months of follow-up, so its KM median is NA
#                wherever too few have closed yet (a genuine "we can't say"
#                rather than a falsely-fast number). All comparisons stay WITHIN
#                service_name; cross-category times are not comparable. Reuses the
#                metric layer's km_median_ci(), so the trend is the same honest
#                estimator the scorecard uses, sliced by year.
# DEPENDENCIES : dplyr, tidyr, purrr, lubridate, survival (via fn_metrics.R)
# NOTE         : Roxygen @export tags are forward-looking for the planned
#                yyc.open package; these functions are source()d, not installed.
# =============================================================================

#' Theil-Sen robust slope
#'
#' Median of all pairwise point-to-point slopes -- a breakdown-robust trend
#' estimator that, unlike least squares, is not dragged by a single anomalous
#' year. Used to summarise each category's resolution-time trajectory in
#' days-per-year. Pure base R (no mblm dependency).
#'
#' @param x Numeric vector (e.g. cohort years).
#' @param y Numeric vector (e.g. KM medians), same length as x.
#' @return Numeric scalar: median pairwise slope, or NA if fewer than two
#'   finite (x, y) pairs.
#' @export
theil_sen <- function(x, y) {
  ok <- is.finite(x) & is.finite(y)
  x <- x[ok]; y <- y[ok]
  if (length(x) < 2L) return(NA_real_)
  dy <- outer(y, y, "-")
  dx <- outer(x, x, "-")
  sl <- dy[lower.tri(dy)] / dx[lower.tri(dx)]
  stats::median(sl[is.finite(sl)], na.rm = TRUE)
}

#' Per-category resolution-time trend by request-year cohort
#'
#' For each service_name x cohort year, computes the cohort size, share still
#' open at the snapshot, naive median of closed requests, and the Kaplan-Meier
#' median (with 95% CI) treating open requests as right-censored. The KM median
#' is only computed for cohorts with at least min_events closures, so immature
#' recent cohorts surface as NA instead of a biased-fast estimate.
#'
#' @param surv_df Tibble from prep_survival_frame() (must carry requested_dt,
#'   t_days, event, service_name).
#' @param min_events Integer scalar. Minimum closures in a cohort before a KM
#'   median is reported. Default 30.
#' @return Tibble: one row per service_name x cohort_year with n, n_closed,
#'   pct_open, naive_median, km_median_days, km_lcl, km_ucl, backlog_gap.
#' @export
build_temporal_trends <- function(surv_df, min_events = 30L) {
  surv_df |>
    dplyr::filter(!is.na(service_name), !is.na(requested_dt)) |>
    dplyr::mutate(cohort_year = lubridate::year(requested_dt)) |>
    tidyr::nest(.by = c(service_name, cohort_year)) |>
    dplyr::mutate(
      metrics = purrr::map(data, function(d) {
        n      <- nrow(d)
        closed <- d$t_days[d$event == 1L]
        km     <- if (sum(d$event) >= min_events) km_median_ci(d$t_days, d$event)
                  else c(median = NA_real_, lcl = NA_real_, ucl = NA_real_)
        dplyr::tibble(
          n              = n,
          n_closed       = length(closed),
          pct_open       = 1 - length(closed) / n,
          naive_median   = if (length(closed)) stats::median(closed) else NA_real_,
          km_median_days = km[["median"]],
          km_lcl         = km[["lcl"]],
          km_ucl         = km[["ucl"]]
        )
      })
    ) |>
    dplyr::select(-data) |>
    tidyr::unnest(metrics) |>
    dplyr::mutate(backlog_gap = km_median_days - naive_median) |>
    dplyr::arrange(service_name, cohort_year)
}

#' Summarise each category's trend direction
#'
#' Collapses the per-cohort trend table to one row per category: a Theil-Sen
#' slope in days-per-year over the cohorts with an estimable KM median and an
#' adequate base, plus first/last medians and a coarse direction label. Only
#' categories with at least min_valid_years estimable cohorts are summarised
#' (a slope on two points is not a trend).
#'
#' @param trends Tibble from build_temporal_trends().
#' @param min_valid_years Integer. Minimum estimable cohorts. Default 4.
#' @param min_n Integer. Minimum cohort size to count a cohort. Default 100.
#' @param flat_tol Numeric. |slope| at or below this (days/yr) is "flat".
#'   Default 0.5.
#' @return Tibble: one row per service_name with n_valid_years, first_year,
#'   last_year, km_first, km_last, delta_days, slope_days_per_yr, mean_n,
#'   direction, sorted worsening-first.
#' @export
summarise_trend_direction <- function(trends, min_valid_years = 4L,
                                      min_n = 100L, flat_tol = 0.5) {
  trends |>
    dplyr::filter(!is.na(km_median_days), n >= min_n) |>
    dplyr::summarise(
      n_valid_years     = dplyr::n(),
      first_year        = min(cohort_year),
      last_year         = max(cohort_year),
      km_first          = km_median_days[which.min(cohort_year)],
      km_last           = km_median_days[which.max(cohort_year)],
      slope_days_per_yr = theil_sen(cohort_year, km_median_days),
      mean_n            = mean(n),
      .by = service_name
    ) |>
    dplyr::filter(n_valid_years >= min_valid_years) |>
    dplyr::mutate(
      delta_days = km_last - km_first,
      direction  = dplyr::case_when(
        slope_days_per_yr >  flat_tol ~ "worsening",
        slope_days_per_yr < -flat_tol ~ "improving",
        TRUE                          ~ "flat"
      )
    ) |>
    dplyr::arrange(dplyr::desc(slope_days_per_yr))
}

#' Citywide overall resolution-time trend by year
#'
#' Two complementary headline series per cohort year: (1) the pooled KM median
#' over all responsiveness requests that year -- simple, but its level moves
#' with the changing category mix; and (2) the median across categories of the
#' per-category KM medians -- equal-weighting categories, so it is robust to
#' mix shift (a Simpson's-paradox guard). Read them together: agreement is a
#' real citywide trend, divergence means the mix is doing the talking.
#'
#' @param surv_df Tibble from prep_survival_frame() (responsiveness frame).
#' @param trends Tibble from build_temporal_trends().
#' @return Tibble: one row per cohort_year with n, pooled_km, n_categories,
#'   median_category_km.
#' @export
build_overall_trend <- function(surv_df, trends) {
  pooled <- surv_df |>
    dplyr::filter(!is.na(requested_dt)) |>
    dplyr::mutate(cohort_year = lubridate::year(requested_dt)) |>
    tidyr::nest(.by = cohort_year) |>
    dplyr::mutate(
      n         = purrr::map_int(data, nrow),
      pooled_km = purrr::map_dbl(data, ~ km_median(.x$t_days, .x$event))
    ) |>
    dplyr::select(-data)

  mix_robust <- trends |>
    dplyr::filter(!is.na(km_median_days)) |>
    dplyr::summarise(
      n_categories       = dplyr::n(),
      median_category_km = stats::median(km_median_days),
      .by = cohort_year
    )

  pooled |>
    dplyr::left_join(mix_robust, by = "cohort_year") |>
    dplyr::arrange(cohort_year)
}
