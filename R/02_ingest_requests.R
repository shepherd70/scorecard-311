# =============================================================================
# PROJECT      : scorecard-311
# SCRIPT       : 02_ingest_requests.R
# AUTHOR       : Travis Shepherd
# DATE         : 2026-06-12
# DESCRIPTION  : Incremental windowed ingest of the full 311 dataset
#                (iahh-g8bj, ~7.1M rows at 2026-06-12 snapshot; see
#                config/column_map.R status counts) into SQLite.
#                Safe to interrupt and re-run: completed months are skipped
#                via ingest_log, and rows upsert on request_id.
# LOGIC        : 1. Generate monthly windows from INGEST_START_DATE
#                2. Skip windows already in ingest_log -- EXCEPT a trailing
#                   refresh band (last REFRESH_MONTHS months are always
#                   re-pulled so open requests pick up their closures)
#                3. fetch_window() -> map_columns() -> db_upsert_requests()
#                4. Log each completed window
#                RUNTIME: full 2016->now pull is ~125 windows; expect a few
#                hours on the first run. Subsequent runs touch only the
#                refresh band (~minutes).
# DEPENDENCIES : see 00_setup.R
# =============================================================================

source(here::here("R", "00_setup.R"))

REFRESH_MONTHS <- 6L   # trailing months always re-pulled to capture closures

con <- db_connect()
on.exit(DBI::dbDisconnect(con), add = TRUE)

windows <- month_windows(INGEST_START_DATE)
refresh_floor <- lubridate::floor_date(Sys.Date(), "month") %m-% months(REFRESH_MONTHS)

run_plan <- windows |>
  dplyr::mutate(
    done    = purrr::map_lgl(start, ~ db_window_done(con, .x)),
    refresh = start >= refresh_floor,
    pull    = !done | refresh
  )

message(sprintf("%d windows total | %d already complete | %d to pull",
                nrow(run_plan), sum(run_plan$done), sum(run_plan$pull)))

purrr::pwalk(
  dplyr::filter(run_plan, pull) |> dplyr::select(start, end),
  function(start, end) {
    raw    <- fetch_window(start, end)
    mapped <- map_columns(raw)
    n      <- db_upsert_requests(con, mapped)
    db_log_window(con, start, end, n)
  }
)

# Post-ingest sanity summary ---------------------------------------------------
total <- DBI::dbGetQuery(con, "SELECT COUNT(*) AS n FROM requests")$n
rng   <- DBI::dbGetQuery(con,
  "SELECT MIN(requested_date) AS lo, MAX(requested_date) AS hi FROM requests")
# "Open" excludes terminal statuses AND EXCLUDE_STATUSES (e.g. TO BE DELETED),
# matching what prep_survival_frame() actually analyses.
open_n <- DBI::dbGetQuery(con, sprintf(
  "SELECT COUNT(*) AS n FROM requests WHERE status NOT IN (%s) OR status IS NULL",
  paste(sprintf("'%s'", c(CLOSED_STATUSES, EXCLUDE_STATUSES)), collapse = ", ")))$n

message(sprintf(
  "Ingest complete: %s rows | %s -> %s | %s open/censored (%.1f%%)",
  format(total, big.mark = ","), rng$lo, rng$hi,
  format(open_n, big.mark = ","), 100 * open_n / total
))
