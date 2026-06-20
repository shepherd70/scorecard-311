# =============================================================================
# PROJECT      : scorecard-311
# SCRIPT       : fn_households.R
# AUTHOR       : Travis Shepherd
# DATE         : 2026-06-20
# DESCRIPTION  : Per-household normalization helpers (tracker task 10). Fetches
#                community household counts (2021 federal census) and turns raw
#                311 request volume into a demand/intensity context layer:
#                requests per 1,000 households. This normalizes for community
#                SIZE -- a big community generates more requests simply because
#                more people live there -- so volumes become comparable. It is a
#                CONTEXT layer only; the resolution-time scorecard is unchanged.
# LOGIC        : 1. fetch_households() -> total_private_households per community
#                2. build_household_crosswalk() -> clean comm_code -> households
#                3. build_community_demand() -> join 311 responsiveness counts and
#                   compute annualized requests per 1,000 households. The rate is
#                   undefined (NA) for communities with zero private households
#                   (industrial/commercial areas) -- normalizing volume by a zero
#                   residential base is meaningless, so it is flagged, not forced.
# CAVEAT       : Household currency 2021 (matches the equity overlay). New-growth
#                communities populated after 2021 (e.g. AMBLETON) have no count
#                and drop out -- the same coverage gap as equity. The request
#                count is ALL responsiveness requests (not winter-restricted):
#                seasonal scoring is about resolution-time fairness, demand counts
#                every reported problem.
# DEPENDENCIES : dplyr; RSocrata via the fetch path.
# NOTE         : Roxygen @export tags are forward-looking for the planned
#                yyc.open package; these functions are source()d, not installed.
# =============================================================================

# A 2021 household count is a stale denominator wherever a community grew since
# 2021. The rate explodes on tiny bases: new-growth communities mid-build in
# 2021 (e.g. Pine Creek: 85 households, but ~17 requests/household/yr implied --
# impossible) and very small communities give unreliable rates. Below this base
# the rate is flagged low-confidence: it catches every implausible (>2 req/hh/yr)
# case, all of which sit under ~300 households, while keeping 185 of 206
# communities (97% of requests). Established communities (>=1,000 households)
# top out at a plausible ~1.9 requests/household/yr.
MIN_HOUSEHOLDS_RELIABLE <- 500L

#' Fetch community household counts (2021 federal census)
#'
#' @param dataset_id Character. Socrata dataset ID. Defaults to DATASET_HOUSEHOLDS.
#' @param app_token Character or NULL. Socrata app token.
#' @return data.frame with community_code, community_name,
#'   total_private_households, avg_household_size.
#' @export
fetch_households <- function(dataset_id = DATASET_HOUSEHOLDS,
                             app_token  = APP_TOKEN) {
  url <- build_soql_url(
    dataset_id,
    select = "community_code, community_name, total_private_households, avg_household_size"
  )
  message("Fetching 2021 census households by community ...")
  out <- RSocrata::read.socrata(url, app_token = app_token)
  message(sprintf("  ... %d community household records", nrow(out)))
  out
}

#' Build a community-code -> households crosswalk
#'
#' Cleans the raw census pull to a tidy comm_code keyed table. Joins to the 311
#' data are on comm_code (stable) rather than name.
#'
#' @param households_raw data.frame from fetch_households().
#' @param currency Character. Vintage label stored alongside (default "2021").
#' @return Tibble: comm_code (UPPER, trimmed), census_name, households (numeric),
#'   avg_hh_size (numeric), households_currency. One row per comm_code.
#' @export
build_household_crosswalk <- function(households_raw, currency = "2021") {
  households_raw |>
    dplyr::mutate(
      comm_code   = toupper(trimws(community_code)),
      households  = as.numeric(total_private_households),
      avg_hh_size = as.numeric(avg_household_size)
    ) |>
    dplyr::filter(!is.na(comm_code), nzchar(comm_code)) |>
    # Aggregate any duplicate codes; avg_hh_size is household-weighted (computed
    # as sum(hh*size)/sum(hh) so it doesn't depend on summarise() column order).
    dplyr::summarise(
      census_name = dplyr::first(community_name),
      hh_x_size   = sum(households * avg_hh_size, na.rm = TRUE),
      households  = sum(households, na.rm = TRUE),
      .by = comm_code
    ) |>
    dplyr::mutate(
      avg_hh_size = dplyr::if_else(households > 0, hh_x_size / households, NA_real_),
      households_currency = currency
    ) |>
    dplyr::select(comm_code, census_name, households, avg_hh_size,
                  households_currency)
}

#' Normalize 311 request volume by community households
#'
#' Joins per-community responsiveness request counts to the household crosswalk
#' and computes annualized requests per 1,000 households. The rate is NA where
#' households are zero or absent (the normalization base is undefined), with a
#' has_households flag so coverage is explicit.
#'
#' @param request_counts Tibble: comm_code, comm_name (311 side), n_requests.
#' @param crosswalk Tibble from build_household_crosswalk().
#' @param frame_years Numeric. Length of the request window in years, so the
#'   rate is per year (default 1 = report the window total).
#' @return Tibble: comm_code, comm_name, households, avg_hh_size, n_requests,
#'   req_per_1k_hh_yr, has_households, reliable_base (households >=
#'   MIN_HOUSEHOLDS_RELIABLE), households_currency. Reliable cells first, then by
#'   rate descending (NA last).
#' @export
build_community_demand <- function(request_counts, crosswalk, frame_years = 1,
                                   min_households = MIN_HOUSEHOLDS_RELIABLE) {
  stopifnot(frame_years > 0)
  request_counts |>
    dplyr::mutate(comm_code = toupper(trimws(comm_code))) |>
    dplyr::left_join(
      dplyr::select(crosswalk, comm_code, households, avg_hh_size,
                    households_currency),
      by = "comm_code"
    ) |>
    dplyr::mutate(
      has_households   = !is.na(households) & households > 0,
      reliable_base    = has_households & households >= min_households,
      req_per_1k_hh_yr = dplyr::if_else(
        has_households,
        1000 * n_requests / households / frame_years,
        NA_real_)
    ) |>
    dplyr::arrange(dplyr::desc(reliable_base), dplyr::desc(req_per_1k_hh_yr))
}
