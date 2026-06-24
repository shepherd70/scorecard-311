# =============================================================================
# PROJECT      : scorecard-311
# SCRIPT       : 09_backlog_aging.R
# AUTHOR       : Travis Shepherd
# DATE         : 2026-06-20
# DESCRIPTION  : Open-backlog aging layer (tracker task 25). Ages every
#                currently-open responsiveness request at the data snapshot and
#                reports the distribution, per-category summary, and oldest-open
#                leaderboard -- "what is open right now, and how old is it?"
# LOGIC        : 1. Snapshot = max(updated/closed) over the WHOLE store (same
#                   observation time the metric layer censors at).
#                2. Pull only OPEN rows (status not terminal/excluded) across all
#                   years -- so genuinely ancient open items surface.
#                3. Drop non-responsiveness classes (capital works legitimately
#                   stay open for years; counting them would fake a backlog).
#                4. age_days = snapshot - requested_date; then distribution,
#                   per-category summary, oldest leaderboard.
# DEPENDENCIES : see 00_setup.R (must run 02_ingest_requests.R first)
# =============================================================================

source(here::here("R", "00_setup.R"))

con <- db_connect()
on.exit(DBI::dbDisconnect(con), add = TRUE)

# 1. Snapshot (whole-store observation time) ----------------------------------
snap <- DBI::dbGetQuery(con,
  "SELECT MAX(updated_date) AS mu, MAX(closed_date) AS mc FROM requests")
snapshot <- max(lubridate::as_datetime(c(snap$mu, snap$mc)), na.rm = TRUE)

# 2. Open rows only (vocabulary-driven; all years) ----------------------------
terminal <- c(CLOSED_STATUSES, EXCLUDE_STATUSES)
ph <- paste(rep("?", length(terminal)), collapse = ", ")
open_df <- DBI::dbGetQuery(con, sprintf(
  "SELECT request_id, requested_date, status, service_name, comm_name
     FROM requests WHERE status IS NOT NULL AND status NOT IN (%s)", ph),
  params = as.list(terminal)) |>
  dplyr::as_tibble()

# 3. Responsiveness scope + 4. age -------------------------------------------
open_df <- open_df |>
  dplyr::mutate(service_class = classify_service(service_name)) |>
  dplyr::filter(!service_class %in% RESPONSIVENESS_EXCLUDED_CLASSES) |>
  dplyr::mutate(
    requested_dt = lubridate::as_datetime(requested_date),
    age_days     = as.numeric(difftime(snapshot, requested_dt, units = "days"))
  ) |>
  dplyr::filter(!is.na(age_days), age_days >= 0)

message(sprintf("Snapshot %s. Open responsiveness requests: %s.",
                format(snapshot, "%Y-%m-%d"),
                format(nrow(open_df), big.mark = ",")))

# Build outputs ----------------------------------------------------------------
backlog_distribution <- backlog_age_distribution(open_df)
backlog_aging        <- summarise_backlog_by_category(open_df, min_n = 10L)
backlog_oldest       <- oldest_open(open_df, n = 200L)

# Report -----------------------------------------------------------------------
n_open    <- nrow(open_df)
over_365  <- sum(open_df$age_days > 365)
over_730  <- sum(open_df$age_days > 730)
message(sprintf("Backlog: median age %.0fd; %s open > 1yr (%.1f%%); %s open > 2yr (%.1f%%).",
                stats::median(open_df$age_days),
                format(over_365, big.mark = ","), 100 * over_365 / n_open,
                format(over_730, big.mark = ","), 100 * over_730 / n_open))

cat("\n=== Open-backlog age distribution ===\n")
print(as.data.frame(backlog_distribution), row.names = FALSE)

cat("\n=== Largest backlogs (by open count) ===\n")
print(as.data.frame(utils::head(backlog_aging, 8)), row.names = FALSE)

cat("\n=== Oldest-aging backlogs (median age, >= 50 open) ===\n")
aged <- backlog_aging[backlog_aging$n_open >= 50, ]
print(as.data.frame(utils::head(aged[order(-aged$median_age_days), ], 8)), row.names = FALSE)

cat("\n=== Oldest individual open requests ===\n")
print(as.data.frame(utils::head(backlog_oldest, 8)), row.names = FALSE)

# One-row headline summary (median age can't be recomputed in the slim deploy DB,
# which omits the open-but-unscored request rows -- so persist it here).
backlog_overall <- dplyr::tibble(
  snapshot        = format(snapshot, "%Y-%m-%d"),
  n_open          = n_open,
  median_age_days = stats::median(open_df$age_days),
  p90_age_days    = stats::quantile(open_df$age_days, 0.90, names = FALSE),
  share_over_365  = over_365 / n_open,
  share_over_730  = over_730 / n_open,
  oldest_age_days = max(open_df$age_days)
)

# Persist -----------------------------------------------------------------------
DBI::dbWriteTable(con, "backlog_aging",        backlog_aging,        overwrite = TRUE)
DBI::dbWriteTable(con, "backlog_distribution", backlog_distribution, overwrite = TRUE)
DBI::dbWriteTable(con, "backlog_oldest",       backlog_oldest,       overwrite = TRUE)
DBI::dbWriteTable(con, "backlog_overall",      backlog_overall,      overwrite = TRUE)
if (requireNamespace("readr", quietly = TRUE)) {
  readr::write_csv(backlog_aging,        here::here("output", "backlog_aging.csv"))
  readr::write_csv(backlog_distribution, here::here("output", "backlog_distribution.csv"))
  readr::write_csv(backlog_oldest,       here::here("output", "backlog_oldest.csv"))
  readr::write_csv(backlog_overall,      here::here("output", "backlog_overall.csv"))
} else {
  utils::write.csv(backlog_aging,        here::here("output", "backlog_aging.csv"),        row.names = FALSE)
  utils::write.csv(backlog_distribution, here::here("output", "backlog_distribution.csv"), row.names = FALSE)
  utils::write.csv(backlog_oldest,       here::here("output", "backlog_oldest.csv"),       row.names = FALSE)
  utils::write.csv(backlog_overall,      here::here("output", "backlog_overall.csv"),      row.names = FALSE)
}
message("\nWrote backlog_aging + backlog_distribution + backlog_oldest + backlog_overall.")
