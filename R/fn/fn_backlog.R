# =============================================================================
# PROJECT      : scorecard-311
# SCRIPT       : fn_backlog.R
# AUTHOR       : Travis Shepherd
# DATE         : 2026-06-20
# DESCRIPTION  : Open-backlog aging layer (tracker task 25). The scorecard's KM
#                view answers "how long do requests take to close"; this answers
#                the operational complement -- "what is open RIGHT NOW, and how
#                old is it?" -- working directly off the still-open records.
# LOGIC        : Each open request is aged at the data snapshot (age_days =
#                snapshot - requested_date). From that one column: a bucketed age
#                distribution, a per-category summary (median / p90 / share over
#                a year), and the oldest-open leaderboard. Non-responsiveness
#                classes (esp. multi-year capital works that legitimately stay
#                open) are excluded upstream so they are not mislabeled backlog.
# DEPENDENCIES : dplyr (these fns take a frame that already carries age_days).
# NOTE         : Roxygen @export tags are forward-looking for the planned
#                yyc.open package; these functions are source()d, not installed.
# =============================================================================

# Canonical age buckets, coarse-to-old. Used by backlog_age_distribution().
BACKLOG_AGE_BREAKS <- c(-Inf, 30, 90, 180, 365, 730, Inf)
BACKLOG_AGE_LABELS <- c("0-30d", "31-90d", "91-180d", "181-365d", "1-2yr", ">2yr")

#' Bucketed age distribution of the open backlog
#'
#' @param open_df Tibble of currently-open requests with an age_days column.
#' @return Tibble: bucket (ordered coarse->old), n_open, share; rows in
#'   canonical age order, share summing to 1.
#' @export
backlog_age_distribution <- function(open_df) {
  open_df |>
    dplyr::mutate(
      bucket = cut(age_days, breaks = BACKLOG_AGE_BREAKS,
                   labels = BACKLOG_AGE_LABELS, right = TRUE)
    ) |>
    dplyr::count(bucket, name = "n_open") |>
    dplyr::mutate(
      share  = n_open / sum(n_open),
      bucket = as.character(bucket)
    ) |>
    dplyr::arrange(factor(bucket, levels = BACKLOG_AGE_LABELS))
}

#' Per-category open-backlog summary
#'
#' @param open_df Tibble of open requests with service_name and age_days.
#' @param min_n Integer. Minimum open requests for a category to be reported.
#'   Default 10.
#' @return Tibble: one row per service_name with n_open, median_age_days,
#'   p90_age_days, max_age_days, n_over_365, share_over_365; biggest backlogs
#'   first.
#' @export
summarise_backlog_by_category <- function(open_df, min_n = 10L) {
  open_df |>
    dplyr::filter(!is.na(service_name)) |>
    dplyr::summarise(
      n_open         = dplyr::n(),
      median_age_days = stats::median(age_days),
      p90_age_days    = stats::quantile(age_days, 0.90, names = FALSE),
      max_age_days    = max(age_days),
      n_over_365      = sum(age_days > 365),
      share_over_365  = mean(age_days > 365),
      .by = service_name
    ) |>
    dplyr::filter(n_open >= min_n) |>
    dplyr::arrange(dplyr::desc(n_open))
}

#' Oldest currently-open requests (the leaderboard)
#'
#' @param open_df Tibble of open requests with request_id, service_name,
#'   comm_name, requested_date, status, age_days.
#' @param n Integer. How many to return. Default 200.
#' @return Tibble of the n oldest open requests, oldest first.
#' @export
oldest_open <- function(open_df, n = 200L) {
  keep <- intersect(
    c("request_id", "service_name", "comm_name", "requested_date", "status", "age_days"),
    names(open_df))
  open_df |>
    dplyr::arrange(dplyr::desc(age_days)) |>
    head(n) |>
    dplyr::select(dplyr::all_of(keep))
}
