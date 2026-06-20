# =============================================================================
# PROJECT      : scorecard-311
# SCRIPT       : 07_trends.R
# AUTHOR       : Travis Shepherd
# DATE         : 2026-06-20
# DESCRIPTION  : Responsiveness-over-time layer (tracker task 23). Builds a
#                per-category Kaplan-Meier resolution-time trend by request-year
#                cohort -- the time dimension the cross-sectional scorecard
#                lacks. Answers: is the City getting faster or slower, and where?
# LOGIC        : 1. Read the FULL history (2016->), not just the 3-year scorecard
#                   frame -- a trend needs runway.
#                2. prep_survival_frame(): t_days + event, censored at snapshot.
#                3. Same scope as 03: classify_service() exclusion + winter-only
#                   restriction, so years are like-for-like.
#                4. build_temporal_trends() per service_name x cohort year.
#                5. summarise_trend_direction(): Theil-Sen days/yr per category.
#                6. build_overall_trend(): pooled + mix-robust citywide series.
#                Writes SQLite tables + CSVs and prints the biggest movers.
# CAVEAT       : Pre-2021 operational practice differs (see README); the trend
#                shows that change rather than hiding it. The most recent cohort
#                is right-censored -- its KM median is NA where too few have
#                closed yet, by design.
# DEPENDENCIES : see 00_setup.R (must run 02_ingest_requests.R first)
# =============================================================================

source(here::here("R", "00_setup.R"))

TREND_FROM <- as.Date("2016-01-01")   # full ingested history

con <- db_connect()
on.exit(DBI::dbDisconnect(con), add = TRUE)

requests <- DBI::dbGetQuery(con,
  "SELECT request_id, requested_date, updated_date, closed_date, status, service_name
     FROM requests WHERE requested_date >= ?",
  params = list(format(TREND_FROM, "%Y-%m-%dT00:00:00"))) |>
  dplyr::as_tibble()

message(sprintf("Trend frame: %s requests since %s",
                format(nrow(requests), big.mark = ","), TREND_FROM))

surv_df <- prep_survival_frame(requests)

# Same responsiveness scope as 03_build_metrics.R -----------------------------
surv_df <- surv_df |>
  dplyr::mutate(service_class = classify_service(service_name)) |>
  dplyr::filter(!service_class %in% RESPONSIVENESS_EXCLUDED_CLASSES)

seasonality    <- detect_winter_seasonal(surv_df)
seasonal_names <- seasonality$service_name[seasonality$is_winter_seasonal]
surv_df        <- restrict_to_winter(surv_df, seasonal_names)
season_lookup  <- surv_df |> dplyr::distinct(service_name, season_scope)

message(sprintf("Responsiveness frame after scope/seasonal: %s rows, %d categories",
                format(nrow(surv_df), big.mark = ","),
                dplyr::n_distinct(surv_df$service_name)))

# Per-category x cohort-year trend --------------------------------------------
temporal_trends <- build_temporal_trends(surv_df, min_events = 30L) |>
  dplyr::left_join(season_lookup, by = "service_name")

# Per-category trend direction (Theil-Sen days/yr) ----------------------------
temporal_trend_summary <- summarise_trend_direction(temporal_trends)

# Citywide overall trend (pooled + mix-robust) --------------------------------
temporal_overall <- build_overall_trend(surv_df, temporal_trends)

# Persist ----------------------------------------------------------------------
DBI::dbWriteTable(con, "temporal_trends",        temporal_trends,        overwrite = TRUE)
DBI::dbWriteTable(con, "temporal_trend_summary", temporal_trend_summary, overwrite = TRUE)
DBI::dbWriteTable(con, "temporal_overall",       temporal_overall,       overwrite = TRUE)
if (requireNamespace("readr", quietly = TRUE)) {
  readr::write_csv(temporal_trends,        here::here("output", "temporal_trends.csv"))
  readr::write_csv(temporal_trend_summary, here::here("output", "temporal_trend_summary.csv"))
  readr::write_csv(temporal_overall,       here::here("output", "temporal_overall.csv"))
} else {
  utils::write.csv(temporal_trends,        here::here("output", "temporal_trends.csv"),        row.names = FALSE)
  utils::write.csv(temporal_trend_summary, here::here("output", "temporal_trend_summary.csv"), row.names = FALSE)
  utils::write.csv(temporal_overall,       here::here("output", "temporal_overall.csv"),       row.names = FALSE)
}

# Report -----------------------------------------------------------------------
message(sprintf(
  "Temporal trends: %s category x year rows; %d categories summarised for direction.",
  format(nrow(temporal_trends), big.mark = ","), nrow(temporal_trend_summary)))

message("\nCitywide overall trend (pooled KM vs mix-robust median-of-category KM, days):")
print(as.data.frame(temporal_overall), row.names = FALSE)

dir_tab <- table(factor(temporal_trend_summary$direction,
                        levels = c("improving", "flat", "worsening")))
message(sprintf("\nDirection split: improving %d / flat %d / worsening %d.",
                dir_tab[["improving"]], dir_tab[["flat"]], dir_tab[["worsening"]]))

show_cols <- c("service_name", "first_year", "last_year", "km_first", "km_last",
               "delta_days", "slope_days_per_yr", "mean_n")
message("\nMost-worsening categories (largest +days/yr):")
print(utils::head(as.data.frame(temporal_trend_summary[, show_cols]), 8), row.names = FALSE)
message("\nMost-improving categories (largest -days/yr):")
print(utils::head(as.data.frame(
  temporal_trend_summary[order(temporal_trend_summary$slope_days_per_yr), show_cols]), 8),
  row.names = FALSE)
