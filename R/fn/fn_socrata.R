# =============================================================================
# PROJECT      : scorecard-311
# SCRIPT       : fn_socrata.R
# AUTHOR       : Travis Shepherd
# DATE         : 2026-06-12
# DESCRIPTION  : Thin helpers around RSocrata for building SoQL query URLs and
#                pulling windowed extracts from the Calgary portal.
# LOGIC        : build_soql_url() assembles a resource URL with $select/$where/
#                $limit; fetch_window() pulls one date window (RSocrata handles
#                paging internally); both stay dataset-agnostic so they can be
#                lifted into the future yyc.open package unchanged.
# DEPENDENCIES : RSocrata, utils (URLencode), lubridate, dplyr
# NOTE         : Roxygen @export tags are forward-looking for the planned
#                yyc.open package; these functions are source()d, not
#                installed, so the tags are currently inert.
# =============================================================================

#' Build a Socrata SoQL resource URL
#'
#' Assembles a full SODA 2.x resource URL with optional SoQL parameters.
#' Parameter values are URL-encoded; reserved SoQL syntax is preserved.
#'
#' @param dataset_id Character scalar. 9-character Socrata dataset ID
#'   (e.g. "iahh-g8bj").
#' @param select Character scalar or NULL. SoQL $select clause, e.g.
#'   "service_request_id, requested_date".
#' @param where Character scalar or NULL. SoQL $where clause, e.g.
#'   "requested_date >= '2024-01-01'".
#' @param limit Integer scalar or NULL. SoQL $limit. NULL lets RSocrata
#'   page through the full result set.
#' @param domain Character scalar. Portal domain. Defaults to SOCRATA_DOMAIN.
#' @return Character scalar: the full resource URL.
#' @export
build_soql_url <- function(dataset_id,
                           select = NULL,
                           where  = NULL,
                           limit  = NULL,
                           domain = SOCRATA_DOMAIN) {
  stopifnot(is.character(dataset_id), length(dataset_id) == 1L)
  base <- sprintf("https://%s/resource/%s.json", domain, dataset_id)
  params <- c(
    if (!is.null(select)) paste0("$select=", utils::URLencode(select, reserved = FALSE)),
    if (!is.null(where))  paste0("$where=",  utils::URLencode(where,  reserved = FALSE)),
    if (!is.null(limit))  paste0("$limit=",  as.integer(limit))
  )
  if (length(params) == 0L) return(base)
  paste0(base, "?", paste(params, collapse = "&"))
}

#' Fetch one date window of 311 requests
#'
#' Pulls all rows whose requested_date falls in [start, end). RSocrata
#' transparently pages 1000-row chunks, so a one-month window (~30-60k rows)
#' returns as a single data.frame. Keep windows monthly: small enough to
#' retry cheaply on failure, large enough to keep request counts sane.
#'
#' @param start Date scalar. Window start (inclusive).
#' @param end Date scalar. Window end (exclusive).
#' @param dataset_id Character scalar. Socrata dataset ID. Defaults to
#'   DATASET_311.
#' @param app_token Character scalar or NULL. Socrata app token.
#' @param date_field Character scalar. Socrata name of the request-created
#'   timestamp field. Defaults to the mapped requested_date.
#' @return data.frame of raw Socrata rows (zero rows if window is empty).
#' @export
fetch_window <- function(start,
                         end,
                         dataset_id = DATASET_311,
                         app_token  = APP_TOKEN,
                         date_field = COLUMN_MAP[["requested_date"]]) {
  stopifnot(inherits(start, "Date"), inherits(end, "Date"), start < end)
  where <- sprintf(
    "%s >= '%sT00:00:00' AND %s < '%sT00:00:00'",
    date_field, format(start, "%Y-%m-%d"),
    date_field, format(end,   "%Y-%m-%d")
  )
  url <- build_soql_url(dataset_id, where = where)
  message(sprintf("  pulling %s -> %s ...", start, end))
  out <- RSocrata::read.socrata(url, app_token = app_token)
  message(sprintf("  ... %s rows", format(nrow(out), big.mark = ",")))
  out
}

#' Generate monthly ingest windows
#'
#' @param from Date scalar. First day to cover.
#' @param to Date scalar. Last day to cover (window extends past it to the
#'   next month boundary).
#' @return Tibble with columns start, end (Date), one row per month.
#' @export
month_windows <- function(from, to = Sys.Date()) {
  stopifnot(inherits(from, "Date"), from <= to)
  starts <- seq(lubridate::floor_date(from, "month"),
                lubridate::floor_date(to,   "month"),
                by = "month")
  dplyr::tibble(start = starts,
                end   = lubridate::`%m+%`(starts, lubridate::period(months = 1)))
}
