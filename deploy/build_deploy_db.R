# =============================================================================
# PROJECT      : scorecard-311
# SCRIPT       : deploy/build_deploy_db.R
# AUTHOR       : Travis Shepherd
# DATE         : 2026-06-20
# DESCRIPTION  : Builds a SLIM SQLite for shinyapps.io deployment (tracker task
#                22). The full store (~1.9 GB) cannot be bundled with the app;
#                the dashboard only ever needs (a) the small precomputed tables
#                and (b) raw request rows for the SCORED cells a user can drill
#                into (the on-demand KM curves). This copies the former and a
#                minimal projection of the latter into data/processed/
#                yyc311_deploy.sqlite, which global.R prefers when present.
# LOGIC        : 1. copy precomputed tables verbatim
#                2. slim requests = analysis-frame rows for scored (service x
#                   community) cells, only the 7 columns cell_survival() reads
#                3. store the build snapshot in a meta table so the deployed app
#                   censors at exactly the same instant as the scorecard build
# DEPENDENCIES : see R/00_setup.R; run R/03..06 first so the tables exist.
# =============================================================================

source(here::here("R", "00_setup.R"))

ANALYSIS_FROM <- format(
  lubridate::floor_date(Sys.Date(), "year") - lubridate::years(3),
  "%Y-%m-%dT00:00:00")
DEPLOY_DB <- here::here("data", "processed", "yyc311_deploy.sqlite")
if (file.exists(DEPLOY_DB)) invisible(file.remove(DEPLOY_DB))

src <- db_connect()
on.exit(DBI::dbDisconnect(src), add = TRUE)

# Scored cells = the only (community, category) pairs the UI lets a user pick.
scored <- DBI::dbGetQuery(src,
  "SELECT DISTINCT service_name, comm_name FROM scorecard
   WHERE km_median_days IS NOT NULL") |> dplyr::as_tibble()

# Slim requests: analysis-frame rows, only the columns cell_survival() selects.
req <- DBI::dbGetQuery(src,
  "SELECT request_id, requested_date, updated_date, closed_date, status,
          service_name, comm_name
   FROM requests WHERE requested_date >= ?",
  params = list(ANALYSIS_FROM)) |> dplyr::as_tibble()
slim <- dplyr::semi_join(req, scored, by = c("service_name", "comm_name"))

# Snapshot over the FULL analysis frame -- identical to 03_build_metrics.R and
# global.R, so deployed curves censor at the same instant as the scorecard.
snap <- DBI::dbGetQuery(src,
  "SELECT MAX(updated_date) a, MAX(closed_date) b FROM requests
   WHERE requested_date >= ?", params = list(ANALYSIS_FROM))
snapshot <- max(c(snap$a, snap$b), na.rm = TRUE)

# Precomputed tables to carry over (whichever exist).
want    <- c("scorecard", "citywide", "equity_index", "seasonality",
             "community_households",
             # extended-analysis layers (tasks 23-26)
             "temporal_trends", "temporal_trend_summary", "temporal_overall",
             "demand_coupling", "demand_coupling_monthly", "demand_coupling_overall",
             "backlog_aging", "backlog_distribution", "backlog_oldest", "backlog_overall",
             "spatial_communities", "spatial_autocorr", "spatial_overall")
present <- intersect(want, DBI::dbListTables(src))

dst <- DBI::dbConnect(RSQLite::SQLite(), DEPLOY_DB)
for (t in present) DBI::dbWriteTable(dst, t, DBI::dbReadTable(src, t),
                                     overwrite = TRUE)
DBI::dbWriteTable(dst, "requests", as.data.frame(slim), overwrite = TRUE)
invisible(DBI::dbExecute(dst,
  "CREATE INDEX IF NOT EXISTS idx_requests_svc_comm ON requests(service_name, comm_name)"))
DBI::dbWriteTable(dst, "meta",
  data.frame(key   = c("snapshot", "analysis_from", "built"),
             value = c(snapshot, ANALYSIS_FROM, format(Sys.time(), "%Y-%m-%d %H:%M:%S")),
             stringsAsFactors = FALSE),
  overwrite = TRUE)
invisible(DBI::dbExecute(dst, "VACUUM"))
DBI::dbDisconnect(dst)

mb <- file.info(DEPLOY_DB)$size / 1024^2
message(sprintf(
  "Deploy DB: %s | %s slim request rows (%s scored cells) | %.1f MB | tables: %s + requests + meta",
  basename(DEPLOY_DB), format(nrow(slim), big.mark = ","),
  format(nrow(scored), big.mark = ","), mb, paste(present, collapse = ", ")))
