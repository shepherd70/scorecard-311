# =============================================================================
# PROJECT      : scorecard-311
# SCRIPT       : shiny/global.R
# AUTHOR       : Travis Shepherd
# DATE         : 2026-06-14
# DESCRIPTION  : Shared setup for the responsiveness dashboard (tracker task 14).
#                Connects to the SQLite store, loads the precomputed scorecard /
#                citywide / equity tables, and exposes a helper that rebuilds a
#                community x category survival frame on demand for KM curves.
#                Reuses the pipeline's own metric layer -- no duplicated logic.
# DEPENDENCIES : shiny, bslib, DT, DBI, RSQLite, dplyr, survival, lubridate, here
# =============================================================================

library(shiny)
library(bslib)
library(DT)
library(DBI)
library(RSQLite)
library(dplyr)
library(survival)

# Project root + shared pipeline logic (config vocab, metric functions) --------
root <- here::here()
source(file.path(root, "config", "column_map.R"))
source(file.path(root, "config", "service_classes.R"))
source(file.path(root, "config", "seasonal.R"))
source(file.path(root, "R", "fn", "fn_metrics.R"))

DB_PATH <- file.path(root, "data", "processed", "yyc311.sqlite")
if (!file.exists(DB_PATH)) {
  stop("Database not found at ", DB_PATH,
       " -- run R/02_ingest_requests.R and R/03..05 first.")
}

con <- DBI::dbConnect(RSQLite::SQLite(), DB_PATH)
shiny::onStop(function() DBI::dbDisconnect(con))

# Composite index so per-cell KM-curve queries stay snappy (idempotent).
DBI::dbExecute(con,
  "CREATE INDEX IF NOT EXISTS idx_requests_svc_comm ON requests(service_name, comm_name)")

# Precomputed tables (small -- load into memory once) --------------------------
.tbl <- function(name) DBI::dbGetQuery(con, sprintf("SELECT * FROM %s", name)) |>
  dplyr::as_tibble()
scorecard <- .tbl("scorecard")
citywide  <- .tbl("citywide")
equity    <- tryCatch(.tbl("equity_index"), error = function(e) NULL)
# Per-household demand context (task 10); absent if 06 hasn't been run.
households <- tryCatch(.tbl("community_households"), error = function(e) NULL)

# Winter-seasonal categories are scored on their active season only (task 11);
# carry the same restriction into the on-demand KM curves so they match the
# scorecard table. Empty/absent table => no restriction (back-compatible).
SEASONAL_NAMES <- tryCatch({
  s <- .tbl("seasonality")
  s$service_name[as.logical(s$is_winter_seasonal)]
}, error = function(e) character(0))

# Analysis window must match 03_build_metrics.R (last 3 full calendar years).
ANALYSIS_FROM <- format(
  lubridate::floor_date(Sys.Date(), "year") - lubridate::years(3),
  "%Y-%m-%dT00:00:00")

# Global censoring snapshot (matches the build: latest activity in the frame).
.snap <- DBI::dbGetQuery(con,
  "SELECT MAX(updated_date) a, MAX(closed_date) b FROM requests WHERE requested_date >= ?",
  params = list(ANALYSIS_FROM))
SNAPSHOT <- lubridate::as_datetime(max(c(.snap$a, .snap$b), na.rm = TRUE))

# Choice vocabularies (scored cells only) --------------------------------------
SCORED        <- dplyr::filter(scorecard, !is.na(km_median_days))
CATEGORIES    <- sort(unique(SCORED$service_name))
COMMUNITIES   <- sort(unique(SCORED$comm_name))

#' Rebuild a community x category survival frame on demand (for KM curves).
#' Returns a tibble with t_days/event (from prep_survival_frame), or NULL.
cell_survival <- function(comm, svc) {
  raw <- DBI::dbGetQuery(con,
    "SELECT request_id, requested_date, updated_date, closed_date, status,
            service_name, comm_name
     FROM requests
     WHERE comm_name = ? AND service_name = ? AND requested_date >= ?",
    params = list(comm, svc, ANALYSIS_FROM)) |>
    dplyr::as_tibble()
  if (nrow(raw) == 0L) return(NULL)
  frame <- prep_survival_frame(raw, snapshot = SNAPSHOT)
  if (svc %in% SEASONAL_NAMES) frame <- restrict_to_winter(frame, SEASONAL_NAMES)
  frame
}

# Modules ----------------------------------------------------------------------
source(file.path(root, "shiny", "modules", "mod_citywide_ranking.R"))
source(file.path(root, "shiny", "modules", "mod_community_detail.R"))
