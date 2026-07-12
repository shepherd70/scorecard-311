# =============================================================================
# PROJECT      : scorecard-311
# SCRIPT       : 00_setup.R
# AUTHOR       : Travis Shepherd
# DATE         : 2026-06-12
# DESCRIPTION  : Session setup -- loads packages, sources function modules and
#                column map, resolves project paths, and validates the Socrata
#                app token. Source this at the top of every pipeline script.
# LOGIC        : 1. Load packages (fail loudly if missing)
#                2. Source config + fn/ modules
#                3. Resolve paths relative to project root (here::here)
#                4. Check YYC_APP_TOKEN env var; warn (not stop) if absent
# DEPENDENCIES : here       - project-root-relative paths, no setwd() fragility
#                RSocrata   - SODA API client with automatic paging
#                DBI        - database interface abstraction
#                RSQLite    - SQLite backend for local request store
#                dplyr      - metric-layer data manipulation
#                tidyr      - reshaping for scorecard tables
#                lubridate  - robust datetime parsing of Socrata timestamps
#                purrr      - vectorized iteration over ingest windows
#                survival   - Kaplan-Meier median for right-censored resolution
# =============================================================================

suppressPackageStartupMessages({
  library(here)
  library(RSocrata)
  library(DBI)
  library(RSQLite)
  library(dplyr)
  library(tidyr)
  library(lubridate)
  library(purrr)
  library(survival)
})

source(here::here("config", "column_map.R"))
source(here::here("config", "service_classes.R"))
source(here::here("config", "seasonal.R"))
source(here::here("R", "fn", "fn_socrata.R"))
source(here::here("R", "fn", "fn_db.R"))
source(here::here("R", "fn", "fn_metrics.R"))
source(here::here("R", "fn", "fn_equity.R"))
source(here::here("R", "fn", "fn_households.R"))
source(here::here("R", "fn", "fn_trends.R"))
source(here::here("R", "fn", "fn_demand_coupling.R"))
source(here::here("R", "fn", "fn_backlog.R"))
source(here::here("R", "fn", "fn_spatial.R"))
source(here::here("R", "fn", "fn_model.R"))

DB_PATH <- here::here("data", "processed", "yyc311.sqlite")

# Socrata app token -----------------------------------------------------------
# Register (free): https://evergreen.data.socrata.com/signup -> app token,
# then add to ~/.Renviron:   YYC_APP_TOKEN=xxxxxxxxxxxx
# Unauthenticated requests share a throttled pool; with a token you get your
# own generous limit. Pipeline runs without one, just slower / riskier.
APP_TOKEN <- Sys.getenv("YYC_APP_TOKEN", unset = NA_character_)
if (is.na(APP_TOKEN) || !nzchar(APP_TOKEN)) {
  warning(
    "YYC_APP_TOKEN not set in .Renviron -- running against the shared ",
    "(throttled) Socrata pool. Fine for schema discovery; register a free ",
    "token before the full historical pull.",
    call. = FALSE
  )
  APP_TOKEN <- NULL
}

message("Setup complete. DB: ", DB_PATH)
