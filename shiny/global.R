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
# On shinyapps.io the bundle root is passed by app.R (scorecard311.root);
# locally we fall back to here::here(), so runApp("shiny") still works.
root <- getOption("scorecard311.root", default = NULL)
if (is.null(root)) root <- here::here()
source(file.path(root, "config", "column_map.R"))
source(file.path(root, "config", "service_classes.R"))
source(file.path(root, "config", "seasonal.R"))
source(file.path(root, "R", "fn", "fn_metrics.R"))

# DB selection. An explicit override (set by the serverless shinylive bundle's
# app.R, or by tests) wins. Otherwise prefer the slim deploy DB (build_deploy_db.R)
# -- precomputed tables plus scored-cell request rows, what shipped to
# shinyapps.io -- then the precomputed shinylive DB (build_shinylive_data.R, no
# request rows), then the full local store.
DEPLOY_DB    <- file.path(root, "data", "processed", "yyc311_deploy.sqlite")
SHINYLIVE_DB <- file.path(root, "data", "processed", "yyc311_shinylive.sqlite")
FULL_DB      <- file.path(root, "data", "processed", "yyc311.sqlite")
DB_PATH <- getOption("scorecard311.db", default = NULL)
if (is.null(DB_PATH)) {
  DB_PATH <- if (file.exists(DEPLOY_DB)) DEPLOY_DB
             else if (file.exists(SHINYLIVE_DB)) SHINYLIVE_DB
             else FULL_DB
}
if (!file.exists(DB_PATH)) {
  stop("Database not found at ", DB_PATH,
       " -- run R/02_ingest_requests.R and R/03..06, or deploy/build_deploy_db.R.")
}

con <- DBI::dbConnect(RSQLite::SQLite(), DB_PATH)
shiny::onStop(function() DBI::dbDisconnect(con))

# Composite index so per-cell KM-curve queries stay snappy (idempotent). The
# deploy DB already ships it; tolerate a read-only bundle filesystem.
try(DBI::dbExecute(con,
  "CREATE INDEX IF NOT EXISTS idx_requests_svc_comm ON requests(service_name, comm_name)"),
  silent = TRUE)

# Precomputed tables (small -- load into memory once) --------------------------
.tbl <- function(name) DBI::dbGetQuery(con, sprintf("SELECT * FROM %s", name)) |>
  dplyr::as_tibble()
scorecard <- .tbl("scorecard")
citywide  <- .tbl("citywide")
equity    <- tryCatch(.tbl("equity_index"), error = function(e) NULL)
# Per-household demand context (task 10); absent if 06 hasn't been run.
households <- tryCatch(.tbl("community_households"), error = function(e) NULL)

# Extended-analysis layers (tasks 23-26); NULL if 07-10 / the deploy DB predate
# them, so the panels degrade gracefully on an older bundle.
temporal_trends         <- tryCatch(.tbl("temporal_trends"),         error = function(e) NULL)
temporal_trend_summary  <- tryCatch(.tbl("temporal_trend_summary"),  error = function(e) NULL)
temporal_overall        <- tryCatch(.tbl("temporal_overall"),        error = function(e) NULL)
demand_coupling         <- tryCatch(.tbl("demand_coupling"),         error = function(e) NULL)
demand_coupling_monthly <- tryCatch(.tbl("demand_coupling_monthly"), error = function(e) NULL)
demand_coupling_overall <- tryCatch(.tbl("demand_coupling_overall"), error = function(e) NULL)
backlog_aging           <- tryCatch(.tbl("backlog_aging"),           error = function(e) NULL)
backlog_distribution    <- tryCatch(.tbl("backlog_distribution"),    error = function(e) NULL)
backlog_oldest          <- tryCatch(.tbl("backlog_oldest"),          error = function(e) NULL)
backlog_overall         <- tryCatch(.tbl("backlog_overall"),         error = function(e) NULL)
spatial_communities     <- tryCatch(.tbl("spatial_communities"),     error = function(e) NULL)
spatial_autocorr        <- tryCatch(.tbl("spatial_autocorr"),        error = function(e) NULL)
spatial_overall         <- tryCatch(.tbl("spatial_overall"),         error = function(e) NULL)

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
# The deploy DB stores it in meta so the slim request table -- which omits the
# most-recently-updated non-scored rows -- still censors at the same instant.
SNAPSHOT <- tryCatch({
  m <- DBI::dbGetQuery(con, "SELECT value FROM meta WHERE key = 'snapshot'")
  if (nrow(m) == 1L) lubridate::as_datetime(m$value[[1]]) else stop("no meta")
}, error = function(e) {
  s <- DBI::dbGetQuery(con,
    "SELECT MAX(updated_date) a, MAX(closed_date) b FROM requests WHERE requested_date >= ?",
    params = list(ANALYSIS_FROM))
  lubridate::as_datetime(max(c(s$a, s$b), na.rm = TRUE))
})

# Choice vocabularies (scored cells only) --------------------------------------
SCORED        <- dplyr::filter(scorecard, !is.na(km_median_days))
CATEGORIES    <- sort(unique(SCORED$service_name))
COMMUNITIES   <- sort(unique(SCORED$comm_name))

# Precomputed KM curves (deploy/build_shinylive_data.R) -- present only in the
# serverless shinylive bundle, which omits the raw request rows. When present we
# read each cell's curve baked at build time; otherwise we fit it live (below).
HAS_PRECOMPUTED <- all(c("cell_curves", "cell_index") %in% DBI::dbListTables(con))
cell_index_lut  <- if (HAS_PRECOMPUTED) .tbl("cell_index") else NULL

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

#' Kaplan-Meier step function for one community x category as a tibble of
#' day / surv / lower / upper (survival proportions in [0,1]), with the (0, 1)
#' origin prepended so it renders identically to plot.survfit. Source is the
#' precomputed cell_curves table when present (serverless bundle), else a live
#' survfit over the request rows. Returns NULL when no curve can be drawn.
km_steps <- function(comm, svc) {
  if (HAS_PRECOMPUTED) {
    cid <- cell_index_lut$cell_id[cell_index_lut$comm_name == comm &
                                    cell_index_lut$service_name == svc]
    if (length(cid) != 1L) return(NULL)
    cur <- DBI::dbGetQuery(con,
      "SELECT day, surv_pm, lower_pm, upper_pm FROM cell_curves
       WHERE cell_id = ? ORDER BY day", params = list(cid))
    if (nrow(cur) == 0L) return(NULL)
    out <- dplyr::tibble(day = as.numeric(cur$day), surv = cur$surv_pm / 1000,
                         lower = cur$lower_pm / 1000, upper = cur$upper_pm / 1000)
  } else {
    sf <- cell_survival(comm, svc)
    if (is.null(sf) || sum(sf$event) == 0L) return(NULL)
    fit <- survival::survfit(survival::Surv(t_days, event) ~ 1, data = sf)
    out <- dplyr::tibble(day = as.numeric(fit$time), surv = fit$surv,
                         lower = fit$lower, upper = fit$upper)
  }
  out <- dplyr::arrange(out, day)
  # Prepend the (0, 1) origin survfit omits, so the step starts at 100% open
  # (kept even when the first event is a same-day closure, so the drop shows).
  if (out$day[1] > 0 || out$surv[1] < 1) {
    out <- dplyr::bind_rows(
      dplyr::tibble(day = 0, surv = 1, lower = 1, upper = 1), out)
  }
  out
}

# Modules ----------------------------------------------------------------------
source(file.path(root, "shiny", "modules", "mod_citywide_ranking.R"))
source(file.path(root, "shiny", "modules", "mod_community_detail.R"))
source(file.path(root, "shiny", "modules", "mod_trends.R"))
source(file.path(root, "shiny", "modules", "mod_coupling.R"))
source(file.path(root, "shiny", "modules", "mod_backlog.R"))
source(file.path(root, "shiny", "modules", "mod_spatial.R"))
