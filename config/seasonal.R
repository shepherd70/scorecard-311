# =============================================================================
# PROJECT      : scorecard-311
# SCRIPT       : seasonal.R
# AUTHOR       : Travis Shepherd
# DATE         : 2026-06-20
# DESCRIPTION  : Seasonal handling for winter-only 311 services (tracker task
#                11). Calgary's snow/ice field services receive ~zero requests
#                outside winter; the handful that do (1-5/month, ~3% of annual
#                volume) are operationally unrepresentative -- typically leftover
#                or misfiled -- and they close 2-4x faster than the in-season
#                response. Pooling them with the winter caseload biases the
#                resolution-time estimate optimistic and makes community
#                comparisons unlike-for-unlike (a community whose few requests
#                landed off-season looks artificially fast). The metric layer
#                therefore scores these categories on their ACTIVE SEASON only.
# LOGIC        : detect_winter_seasonal() measures each category's winter share
#                data-drivenly and flags the winter-concentrated ones; the
#                threshold is empirical, not assumed (see WINTER_SHARE_THRESHOLD).
#                restrict_to_winter() then drops off-season rows for the flagged
#                categories and tags every row's season_scope. The flag is by the
#                request's TIMING DISTRIBUTION, never its resolution time, so it
#                cannot be circular with the metric it feeds. 03_build_metrics.R
#                writes output/seasonality.csv as an auditable record.
# CAVEAT       : Winter is fixed at Nov-Mar (Calgary snow season). The shoulder
#                months (Oct/Apr) carry small mixed tails and are treated as
#                off-season; widen WINTER_MONTHS to revisit. Detection is share-
#                based, so review the audit table when categories are renamed.
# DEPENDENCIES : dplyr, lubridate (loaded by 00_setup.R before this is sourced)
# =============================================================================

# Winter season = Calgary snow-and-ice service months. Nov-Mar captures >=94%
# of every snow/ice category's annual volume.
WINTER_MONTHS <- c(11L, 12L, 1L, 2L, 3L)

# A category is treated as winter-seasonal when at least this share of its
# requests arrive in WINTER_MONTHS. Empirically the six Calgary snow/ice field
# services all sit at winter_share >= 0.94, while the next-most-winter category
# (a tax inquiry) is 0.79 -- so 0.85 cleanly isolates genuine winter services
# without catching merely winter-leaning ones. Verify against output/seasonality.csv.
WINTER_SHARE_THRESHOLD <- 0.85

# Don't flag a tiny category as seasonal on a handful of winter rows; require a
# stable base. All six snow/ice categories have n >= 1,400.
SEASONAL_MIN_N <- 500L

#' Measure winter seasonality of each service_name
#'
#' @param df Tibble with a service_name column and either a POSIXct
#'   `requested_dt` column (as produced by prep_survival_frame) or a raw
#'   ISO-8601 `requested_date` character column.
#' @param threshold Numeric. Minimum winter share to flag (default
#'   WINTER_SHARE_THRESHOLD).
#' @param min_n Integer. Minimum category volume to be eligible to flag
#'   (default SEASONAL_MIN_N).
#' @return Tibble: one row per service_name with n, winter_n, winter_share, and
#'   is_winter_seasonal, sorted by winter_share descending.
#' @export
detect_winter_seasonal <- function(df, threshold = WINTER_SHARE_THRESHOLD,
                                   min_n = SEASONAL_MIN_N) {
  if (!"requested_dt" %in% names(df)) {
    df$requested_dt <- lubridate::as_datetime(df$requested_date)
  }
  df |>
    dplyr::filter(!is.na(service_name)) |>
    dplyr::mutate(.mon = lubridate::month(requested_dt)) |>
    dplyr::summarise(
      n        = dplyr::n(),
      winter_n = sum(.mon %in% WINTER_MONTHS),
      .by      = service_name
    ) |>
    dplyr::mutate(
      winter_share       = winter_n / n,
      is_winter_seasonal = winter_share >= threshold & n >= min_n
    ) |>
    dplyr::arrange(dplyr::desc(winter_share))
}

#' Restrict winter-seasonal categories to their active season
#'
#' Drops off-season (non-winter) rows for the named seasonal categories and tags
#' every row with season_scope ("winter-only" for seasonal categories scored
#' in-season, "all-year" otherwise). Non-seasonal categories are returned intact.
#'
#' @param df Tibble with service_name and a `requested_dt`/`requested_date`
#'   column (see detect_winter_seasonal()).
#' @param seasonal_names Character vector of service_names to restrict to winter.
#' @return Input tibble with off-season seasonal rows removed and a season_scope
#'   column added (the temporary month helper is dropped).
#' @export
restrict_to_winter <- function(df, seasonal_names) {
  if (!"requested_dt" %in% names(df)) {
    df$requested_dt <- lubridate::as_datetime(df$requested_date)
  }
  df |>
    dplyr::mutate(
      .mon = lubridate::month(requested_dt),
      season_scope = dplyr::if_else(service_name %in% seasonal_names,
                                    "winter-only", "all-year")
    ) |>
    dplyr::filter(season_scope == "all-year" | .mon %in% WINTER_MONTHS) |>
    dplyr::select(-.mon)
}
