# =============================================================================
# PROJECT      : scorecard-311
# SCRIPT       : deploy/build_shinylive_data.R
# AUTHOR       : Travis Shepherd
# DATE         : 2026-06-21
# DESCRIPTION  : Builds an ULTRA-SLIM SQLite for the serverless (shinylive /
#                Cloudflare Pages) build. Unlike deploy/build_deploy_db.R -- which
#                ships 1.06M raw request rows so the shinyapps.io server can fit
#                KM curves on demand -- a browser/webR build must stay under
#                Cloudflare Pages' 25 MiB-per-file limit. So instead of raw rows
#                we PRECOMPUTE each scored cell's Kaplan-Meier curve at build time
#                and store it as a compact, integer-encoded step function. The
#                curves are deterministic at the fixed snapshot, so this is
#                identical to what the server computes per click -- compute-once,
#                not compute-per-request.
# LOGIC        : 1. scored cells = the only (service, community) pairs the UI lets
#                   a user draw (km_median not null).
#                2. rebuild the survival frame EXACTLY as the app does
#                   (prep_survival_frame at the build snapshot + the same winter
#                   restriction), so precomputed curves match the scorecard.
#                3. per cell: survfit -> step function, collapsed to one row per
#                   integer day and encoded as per-mille integers (surv/lo/hi),
#                   keyed by an integer cell_id (strings stored once in cell_index).
#                4. copy the small precomputed tables (scorecard SLIMMED to scored
#                   rows), write cell_curves + cell_index + meta, VACUUM, report.
# DEPENDENCIES : see R/00_setup.R; run R/03..10 first so the tables exist.
# =============================================================================

source(here::here("R", "00_setup.R"))
library(survival)

ANALYSIS_FROM <- format(
  lubridate::floor_date(Sys.Date(), "year") - lubridate::years(3),
  "%Y-%m-%dT00:00:00")
OUT_DB <- here::here("data", "processed", "yyc311_shinylive.sqlite")
if (file.exists(OUT_DB)) invisible(file.remove(OUT_DB))

src <- db_connect()
on.exit(DBI::dbDisconnect(src), add = TRUE)

# 1. Scored cells -- the only curves the UI can draw -------------------------
scored <- DBI::dbGetQuery(src,
  "SELECT DISTINCT service_name, comm_name FROM scorecard
   WHERE km_median_days IS NOT NULL") |> dplyr::as_tibble()
cell_index <- scored |> dplyr::mutate(cell_id = dplyr::row_number())

# Build snapshot -- identical to 03_build_metrics.R / build_deploy_db.R so the
# precomputed curves censor open requests at exactly the scorecard's instant.
snap <- DBI::dbGetQuery(src,
  "SELECT MAX(updated_date) a, MAX(closed_date) b FROM requests
   WHERE requested_date >= ?", params = list(ANALYSIS_FROM))
SNAPSHOT <- lubridate::as_datetime(max(c(snap$a, snap$b), na.rm = TRUE))

# Winter-seasonal categories are scored on their active season only (task 11);
# bake the same restriction into the precomputed curves.
SEASONAL_NAMES <- tryCatch({
  s <- DBI::dbReadTable(src, "seasonality")
  s$service_name[as.logical(s$is_winter_seasonal)]
}, error = function(e) character(0))

# 2. Rebuild the survival frame over scored-cell rows, exactly as the app -----
req <- DBI::dbGetQuery(src,
  "SELECT request_id, requested_date, updated_date, closed_date, status,
          service_name, comm_name
   FROM requests WHERE requested_date >= ?",
  params = list(ANALYSIS_FROM)) |> dplyr::as_tibble()
req   <- dplyr::semi_join(req, scored, by = c("service_name", "comm_name"))
frame <- prep_survival_frame(req, snapshot = SNAPSHOT)
frame <- restrict_to_winter(frame, SEASONAL_NAMES)
frame <- dplyr::inner_join(frame, cell_index, by = c("service_name", "comm_name"))

# 3. Per-cell KM step function -> integer-encoded, one row per integer day -----
# Step function only changes at event (closure) times; collapse multiple closures
# on the same integer day to the day's final (lowest) survival. Encode survival
# and its 95% CI as per-mille integers (0-1000) so the file stays tiny.
make_steps <- function(d, cid) {
  if (sum(d$event) == 0L) return(NULL)                 # no closures -> no curve
  fit <- survival::survfit(survival::Surv(t_days, event) ~ 1, data = d)
  day <- as.integer(round(fit$time)); day[day < 0L] <- 0L
  keep <- !duplicated(day, fromLast = TRUE)            # last (lowest surv) per day
  pm <- function(x) { x <- x[keep]
    ifelse(is.na(x), NA_integer_, as.integer(round(x * 1000))) }
  data.frame(cell_id = cid, day = day[keep],
             surv_pm = pm(fit$surv), lower_pm = pm(fit$lower),
             upper_pm = pm(fit$upper))
}

parts <- split(frame[, c("t_days", "event")], frame$cell_id)
steps <- Map(function(d, cid) make_steps(d, as.integer(cid)), parts, names(parts))
cell_curves <- do.call(rbind, steps)
rownames(cell_curves) <- NULL

n_drawable <- length(unique(cell_curves$cell_id))
message(sprintf("Precomputed %s curve rows across %s drawable cells (of %s scored).",
                format(nrow(cell_curves), big.mark = ","),
                format(n_drawable, big.mark = ","),
                format(nrow(scored), big.mark = ",")))

# 4. Write the slim DB --------------------------------------------------------
# Small precomputed tables copied verbatim, EXCEPT scorecard which we slim to
# scored rows (the unscored n<30 cells are never shown).
want <- c("citywide", "equity_index", "seasonality", "community_households",
          "temporal_trends", "temporal_trend_summary", "temporal_overall",
          "demand_coupling", "demand_coupling_monthly", "demand_coupling_overall",
          "backlog_aging", "backlog_distribution", "backlog_oldest", "backlog_overall",
          "spatial_communities", "spatial_autocorr", "spatial_overall")
present <- intersect(want, DBI::dbListTables(src))

dst <- DBI::dbConnect(RSQLite::SQLite(), OUT_DB)
scorecard_slim <- DBI::dbGetQuery(src,
  "SELECT * FROM scorecard WHERE km_median_days IS NOT NULL")
DBI::dbWriteTable(dst, "scorecard", scorecard_slim, overwrite = TRUE)
for (t in present) DBI::dbWriteTable(dst, t, DBI::dbReadTable(src, t), overwrite = TRUE)

DBI::dbWriteTable(dst, "cell_index",
  as.data.frame(cell_index[, c("cell_id", "service_name", "comm_name")]),
  overwrite = TRUE)
DBI::dbWriteTable(dst, "cell_curves", cell_curves, overwrite = TRUE)
invisible(DBI::dbExecute(dst,
  "CREATE INDEX idx_curves_cell ON cell_curves(cell_id)"))
invisible(DBI::dbExecute(dst,
  "CREATE INDEX idx_cellidx_svc_comm ON cell_index(service_name, comm_name)"))
DBI::dbWriteTable(dst, "meta",
  data.frame(key   = c("snapshot", "analysis_from", "built"),
             value = c(as.character(SNAPSHOT), ANALYSIS_FROM,
                       format(Sys.time(), "%Y-%m-%d %H:%M:%S")),
             stringsAsFactors = FALSE),
  overwrite = TRUE)
invisible(DBI::dbExecute(dst, "VACUUM"))
DBI::dbDisconnect(dst)

mb <- file.info(OUT_DB)$size / 1024^2
message(sprintf(
  "Shinylive DB: %s | %.2f MiB (limit 25) | scorecard %s scored rows | tables: %s",
  basename(OUT_DB), mb, format(nrow(scorecard_slim), big.mark = ","),
  paste(c("scorecard", present, "cell_index", "cell_curves", "meta"), collapse = ", ")))
if (mb >= 24) message("WARNING: approaching the 25 MiB Cloudflare Pages per-file limit.")
