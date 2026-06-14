# =============================================================================
# PROJECT      : scorecard-311
# SCRIPT       : fn_db.R
# AUTHOR       : Travis Shepherd
# DATE         : 2026-06-12
# DESCRIPTION  : SQLite persistence layer for the 311 request store -- schema
#                creation, idempotent upserts keyed on request_id, and ingest
#                bookkeeping so re-runs resume instead of re-pulling.
# LOGIC        : One `requests` table holds mapped/typed rows; `ingest_log`
#                records each completed window so 02_ingest can skip done
#                months. Upsert = INSERT OR REPLACE on request_id, making the
#                whole pipeline safely re-runnable (open requests get updated
#                closed_date/status on later passes).
# DEPENDENCIES : DBI, RSQLite, dplyr, purrr, lubridate
# NOTE         : Roxygen @export tags are forward-looking for the planned
#                yyc.open package; these functions are source()d, not
#                installed, so the tags are currently inert.
# =============================================================================

#' Open (and initialize) the project SQLite database
#'
#' Creates the requests and ingest_log tables on first call; no-op after.
#'
#' @param path Character scalar. Path to the .sqlite file. Defaults to DB_PATH.
#' @return DBI connection object. Caller is responsible for dbDisconnect().
#' @export
db_connect <- function(path = DB_PATH) {
  con <- DBI::dbConnect(RSQLite::SQLite(), path)
  DBI::dbExecute(con, "
    CREATE TABLE IF NOT EXISTS requests (
      request_id     TEXT PRIMARY KEY,
      requested_date TEXT NOT NULL,
      updated_date   TEXT,
      closed_date    TEXT,
      status         TEXT,
      source         TEXT,
      service_name   TEXT,
      agency         TEXT,
      comm_code      TEXT,
      comm_name      TEXT,
      longitude      REAL,
      latitude       REAL
    )")
  DBI::dbExecute(con, "
    CREATE INDEX IF NOT EXISTS idx_requests_comm    ON requests (comm_code)")
  DBI::dbExecute(con, "
    CREATE INDEX IF NOT EXISTS idx_requests_service ON requests (service_name)")
  DBI::dbExecute(con, "
    CREATE INDEX IF NOT EXISTS idx_requests_reqdate ON requests (requested_date)")
  DBI::dbExecute(con, "
    CREATE TABLE IF NOT EXISTS ingest_log (
      window_start TEXT PRIMARY KEY,
      window_end   TEXT NOT NULL,
      n_rows       INTEGER NOT NULL,
      pulled_at    TEXT NOT NULL
    )")
  con
}

#' Map raw Socrata rows to the internal schema
#'
#' Renames per COLUMN_MAP, coerces timestamps to ISO-8601 text (SQLite-safe),
#' and drops unmapped columns. Missing source columns become NA with a
#' warning rather than an error, so a renamed portal field degrades loudly
#' but doesn't kill an overnight pull.
#'
#' @param df data.frame. Raw rows from fetch_window().
#' @return Tibble with internal column names matching the requests table.
#' @export
map_columns <- function(df) {
  if (nrow(df) == 0L) return(dplyr::tibble())
  missing <- setdiff(unname(COLUMN_MAP), names(df))
  if (length(missing) > 0L) {
    warning("Socrata fields absent from pull (check config/column_map.R): ",
            paste(missing, collapse = ", "), call. = FALSE)
  }
  out <- purrr::map(COLUMN_MAP, function(src) {
    if (src %in% names(df)) df[[src]] else rep(NA, nrow(df))
  }) |>
    dplyr::as_tibble()

  date_cols <- c("requested_date", "updated_date", "closed_date")
  # Count non-blank timestamps that fail to parse -- these become NA below.
  # Open requests legitimately have a blank closed_date/updated_date, so only
  # values that were present but unparseable are flagged (same loud-degrade
  # contract as the missing-column warning above and the metric-layer drops).
  parse_fail <- vapply(date_cols, function(col) {
    raw <- as.character(out[[col]])
    sum(!is.na(raw) & nzchar(trimws(raw)) & is.na(lubridate::as_datetime(raw)))
  }, integer(1))
  if (sum(parse_fail) > 0L) {
    warning("Unparseable timestamps coerced to NA (count by column): ",
            paste(sprintf("%s=%d", names(parse_fail), parse_fail),
                  collapse = ", "), call. = FALSE)
  }

  out |>
    dplyr::mutate(
      dplyr::across(dplyr::all_of(date_cols),
                    ~ format(lubridate::as_datetime(.x), "%Y-%m-%dT%H:%M:%S")),
      dplyr::across(c(longitude, latitude), as.numeric),
      request_id = as.character(request_id)
    ) |>
    dplyr::filter(!is.na(request_id))
}

#' Upsert mapped rows into the requests table
#'
#' INSERT OR REPLACE keyed on request_id: later pulls of the same request
#' (e.g. one that has since closed) overwrite the stale row.
#'
#' @param con DBI connection from db_connect().
#' @param df Tibble from map_columns().
#' @return Integer scalar: number of rows written (invisibly).
#' @export
db_upsert_requests <- function(con, df) {
  if (nrow(df) == 0L) return(invisible(0L))
  DBI::dbWriteTable(con, "stg_requests", df, temporary = TRUE, overwrite = TRUE)
  cols <- paste(names(df), collapse = ", ")
  DBI::dbExecute(con, sprintf(
    "INSERT OR REPLACE INTO requests (%s) SELECT %s FROM stg_requests",
    cols, cols))
  DBI::dbRemoveTable(con, "stg_requests")
  invisible(nrow(df))
}

#' Check whether an ingest window is already complete
#'
#' @param con DBI connection.
#' @param start Date scalar. Window start.
#' @return Logical scalar.
#' @export
db_window_done <- function(con, start) {
  n <- DBI::dbGetQuery(con,
    "SELECT COUNT(*) AS n FROM ingest_log WHERE window_start = ?",
    params = list(format(start, "%Y-%m-%d")))$n
  n > 0L
}

#' Record a completed ingest window
#'
#' @param con DBI connection.
#' @param start Date scalar. Window start.
#' @param end Date scalar. Window end.
#' @param n_rows Integer scalar. Rows pulled for the window.
#' @return Invisibly TRUE.
#' @export
db_log_window <- function(con, start, end, n_rows) {
  DBI::dbExecute(con,
    "INSERT OR REPLACE INTO ingest_log (window_start, window_end, n_rows, pulled_at)
     VALUES (?, ?, ?, ?)",
    params = list(format(start, "%Y-%m-%d"), format(end, "%Y-%m-%d"),
                  as.integer(n_rows), format(Sys.time(), "%Y-%m-%dT%H:%M:%S")))
  invisible(TRUE)
}
