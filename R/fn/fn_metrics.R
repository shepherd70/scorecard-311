# =============================================================================
# PROJECT      : scorecard-311
# SCRIPT       : fn_metrics.R
# AUTHOR       : Travis Shepherd
# DATE         : 2026-06-12
# DESCRIPTION  : Resolution-time metric layer. Computes per service_name x
#                community scorecard metrics with explicit handling of
#                right-censoring (still-open requests have no closed_date).
# LOGIC        : Two estimators, reported side by side:
#                (1) naive median/IQR of CLOSED requests only -- simple,
#                    biased optimistic when many requests remain open;
#                (2) Kaplan-Meier median treating open requests as
#                    right-censored at the snapshot date -- the honest number.
#                Divergence between the two is itself diagnostic: a large gap
#                flags categories/communities with chronic open backlogs.
#                All comparisons are WITHIN service_name; cross-category
#                resolution times are not comparable (a pothole and a tax
#                inquiry carry different implicit SLAs).
# DEPENDENCIES : dplyr, tidyr, purrr, survival, lubridate
# NOTE         : Roxygen @export tags are forward-looking for the planned
#                yyc.open package; these functions are source()d, not
#                installed, so the tags are currently inert.
# =============================================================================

#' Prepare a survival-ready analysis frame from the requests table
#'
#' Computes resolution time in days for closed requests and censoring time
#' for open ones. Rows with closed_date earlier than requested_date (data
#' errors) are dropped with a count message.
#'
#' @param requests Tibble. Rows from the requests table (internal names).
#' @param snapshot POSIXct scalar. Censoring time for open requests.
#'   Defaults to the max updated_date observed in the data (NOT Sys.time(),
#'   so an old extract doesn't inflate censoring times).
#' @return Tibble with added columns: t_days (numeric), event (1 = closed,
#'   0 = censored/open).
#' @export
prep_survival_frame <- function(requests, snapshot = NULL) {
  df <- requests |>
    dplyr::filter(!status %in% EXCLUDE_STATUSES) |>
    dplyr::mutate(
      requested_dt = lubridate::as_datetime(requested_date),
      closed_dt    = lubridate::as_datetime(closed_date),
      updated_dt   = lubridate::as_datetime(updated_date)
    )

  if (is.null(snapshot)) {
    snapshot <- max(c(df$updated_dt, df$closed_dt), na.rm = TRUE)
  }

  bad <- df |>
    dplyr::filter(!is.na(closed_dt), closed_dt < requested_dt)
  if (nrow(bad) > 0L) {
    message(format(nrow(bad), big.mark = ","),
            " rows with closed_date < requested_date dropped (data errors).")
  }

  scored <- df |>
    dplyr::anti_join(bad, by = "request_id") |>
    dplyr::mutate(
      event  = dplyr::if_else(status %in% CLOSED_STATUSES & !is.na(closed_dt), 1L, 0L),
      t_days = dplyr::if_else(
        event == 1L,
        as.numeric(difftime(closed_dt, requested_dt, units = "days")),
        as.numeric(difftime(snapshot,  requested_dt, units = "days"))
      )
    )

  neg <- sum(scored$t_days < 0, na.rm = TRUE)
  if (neg > 0L) {
    message(format(neg, big.mark = ","),
            " rows with negative time dropped (requested_date after snapshot).")
  }

  scored |> dplyr::filter(t_days >= 0)
}

#' Kaplan-Meier median resolution time and 95% CI for one group
#'
#' Single survfit returning the median resolution time and its 95% confidence
#' bounds. A bound is NA when the survival curve does not descend far enough
#' for survival:: to report it (e.g. the upper bound is unreached while a large
#' share of requests remain open) -- a genuine "we can't say" rather than zero.
#'
#' @param t_days Numeric vector. Time to closure or censoring, in days.
#' @param event Integer vector. 1 = closed, 0 = censored.
#' @return Named numeric vector c(median, lcl, ucl) in days; all NA when the
#'   group is empty or has no events.
#' @export
km_median_ci <- function(t_days, event) {
  if (length(t_days) == 0L || sum(event) == 0L) {
    return(c(median = NA_real_, lcl = NA_real_, ucl = NA_real_))
  }
  tab <- summary(survival::survfit(survival::Surv(t_days, event) ~ 1))$table
  c(median = unname(tab["median"]),
    lcl    = unname(tab["0.95LCL"]),
    ucl    = unname(tab["0.95UCL"]))
}

#' Kaplan-Meier median resolution time for one group
#'
#' Thin wrapper on km_median_ci() returning just the point median.
#'
#' @param t_days Numeric vector. Time to closure or censoring, in days.
#' @param event Integer vector. 1 = closed, 0 = censored.
#' @return Numeric scalar: KM median in days, or NA if the survival curve
#'   never crosses 0.5 (more than half the requests remain open).
#' @export
km_median <- function(t_days, event) {
  unname(km_median_ci(t_days, event)["median"])
}

#' Build the scorecard: metrics per service_name x community
#'
#' @param surv_df Tibble from prep_survival_frame().
#' @param min_n Integer scalar. Minimum requests for a cell to be scored;
#'   smaller cells return NA metrics (too noisy to rank). Default 30.
#' @return Tibble: one row per service_name x comm_name with n, n_closed,
#'   pct_open, naive median/IQR (closed only), and the KM median with its 95%
#'   confidence bounds (km_median_days, km_lcl, km_ucl).
#' @export
build_scorecard <- function(surv_df, min_n = 30L) {
  surv_df |>
    dplyr::filter(!is.na(comm_name), !is.na(service_name)) |>
    tidyr::nest(.by = c(service_name, comm_name)) |>
    dplyr::mutate(
      metrics = purrr::map(data, function(d) {
        n        <- nrow(d)
        closed   <- d$t_days[d$event == 1L]
        km       <- if (n >= min_n) km_median_ci(d$t_days, d$event)
                    else c(median = NA_real_, lcl = NA_real_, ucl = NA_real_)
        dplyr::tibble(
          n              = n,
          n_closed       = length(closed),
          pct_open       = 1 - length(closed) / n,
          median_closed  = if (n >= min_n) stats::median(closed) else NA_real_,
          iqr_lo         = if (n >= min_n) stats::quantile(closed, 0.25, names = FALSE) else NA_real_,
          iqr_hi         = if (n >= min_n) stats::quantile(closed, 0.75, names = FALSE) else NA_real_,
          km_median_days = km[["median"]],
          km_lcl         = km[["lcl"]],
          km_ucl         = km[["ucl"]]
        )
      })
    ) |>
    dplyr::select(-data) |>
    tidyr::unnest(metrics) |>
    dplyr::mutate(
      backlog_gap = km_median_days - median_closed   # large = chronic open backlog
    ) |>
    dplyr::arrange(service_name, dplyr::desc(km_median_days))
}

#' Rank communities within a service category
#'
#' Percentile rank of KM median within each service_name -- the scorecard's
#' headline equity comparison. Lower percentile = faster service. The point
#' rank is noisy at small cell sizes, so when a citywide reference is supplied
#' each cell is also flagged for whether its 95% KM-median CI excludes the
#' citywide-category median (i.e. whether the gap is distinguishable from
#' sampling noise). The ranking itself stays on the point estimate; the flag
#' tells a reader which ranks to trust.
#'
#' @param scorecard Tibble from build_scorecard().
#' @param citywide Tibble from the citywide per-category rollup (must contain
#'   service_name and km_median_days), or NULL. When supplied, adds
#'   citywide_km_median and distinguishable_from_citywide.
#' @return Input tibble with added km_pctile (0-1, within category) and, when
#'   citywide is given, citywide_km_median plus distinguishable_from_citywide
#'   (TRUE = the cell's 95% CI excludes the citywide median; NA when either
#'   bound is unreached and the comparison can't be made).
#' @export
rank_within_service <- function(scorecard, citywide = NULL) {
  out <- scorecard |>
    dplyr::mutate(
      km_pctile = dplyr::percent_rank(km_median_days),
      .by = service_name
    )
  if (is.null(citywide)) return(out)

  ref <- citywide |>
    dplyr::select(service_name, citywide_km_median = km_median_days)
  out |>
    dplyr::left_join(ref, by = "service_name") |>
    dplyr::mutate(
      distinguishable_from_citywide = dplyr::if_else(
        is.na(km_lcl) | is.na(km_ucl) | is.na(citywide_km_median),
        NA,
        citywide_km_median < km_lcl | citywide_km_median > km_ucl
      )
    )
}
