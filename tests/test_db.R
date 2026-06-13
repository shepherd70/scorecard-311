# =============================================================================
# PROJECT      : 311-scorecard
# SCRIPT       : test_db.R
# AUTHOR       : Travis Shepherd
# DATE         : 2026-06-12
# DESCRIPTION  : DB-layer tests: column mapping edge cases, upsert-on-close
#                semantics, ingest-log resume logic. Uses a temp SQLite file.
#                Run: Rscript tests/test_db.R (from project root)
# DEPENDENCIES : dplyr, purrr, lubridate, DBI, RSQLite
# =============================================================================
suppressPackageStartupMessages({library(dplyr); library(purrr); library(lubridate)
  library(DBI); library(RSQLite)})
source(file.path("config", "column_map.R"))
source(file.path("R", "fn", "fn_db.R"))
DB_PATH <- tempfile(fileext = ".sqlite")

raw <- data.frame(
  service_request_id = c("25-001", "25-002"),
  requested_date = c("2025-06-01T08:00:00", "2025-06-02T09:30:00"),
  updated_date = c("2025-06-05T10:00:00", "2025-06-02T09:30:00"),
  closed_date = c("2025-06-05T10:00:00", NA),
  status_description = c("CLOSED", "OPEN"),
  source = "App", service_name = "Pothole", agency_responsible = "Roads",
  comm_code = c("ACA", "BOW"), comm_name = c("ACADIA", "BOWNESS"),
  longitude = c("-114.05", "-114.20"), latitude = c("51.02", "51.09"))

m <- map_columns(raw)
stopifnot(nrow(m) == 2, is.numeric(m$longitude), is.na(m$closed_date[2]))
w <- tryCatch({map_columns(raw[, setdiff(names(raw), "agency_responsible")]); ""},
              warning = conditionMessage)
stopifnot(grepl("agency_responsible", w))
stopifnot(nrow(map_columns(raw[0, ])) == 0)

con <- db_connect(DB_PATH)
db_upsert_requests(con, m)
m2 <- m; m2$closed_date[2] <- "2025-06-09T12:00:00"; m2$status[2] <- "CLOSED"
db_upsert_requests(con, m2)
chk <- dbGetQuery(con, "SELECT COUNT(*) n, SUM(status='CLOSED') closed FROM requests")
stopifnot(chk$n == 2, chk$closed == 2)
stopifnot(!db_window_done(con, as.Date("2025-06-01")))
db_log_window(con, as.Date("2025-06-01"), as.Date("2025-07-01"), 2L)
stopifnot(db_window_done(con, as.Date("2025-06-01")))
dbDisconnect(con)
cat("ALL DB-LAYER TESTS PASSED\n")
