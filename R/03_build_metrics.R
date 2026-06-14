# =============================================================================
# PROJECT      : scorecard-311
# SCRIPT       : 03_build_metrics.R
# AUTHOR       : Travis Shepherd
# DATE         : 2026-06-12
# DESCRIPTION  : Builds the responsiveness scorecard from the SQLite request
#                store: per service_name x community resolution metrics with
#                naive and Kaplan-Meier medians side by side, plus a citywide
#                per-category reference table. Writes both to SQLite (for the
#                Shiny app) and CSV (for inspection).
# LOGIC        : 1. Read requests for the analysis period (default: last 3
#                   full calendar years -- older operational practice differs
#                   enough to muddy current-state comparisons)
#                2. prep_survival_frame(): t_days + event with censoring at
#                   the data snapshot
#                3. build_scorecard() at category x community grain (min_n=30)
#                4. rank_within_service(): within-category percentile ranks
#                5. Citywide per-category rollup as the comparison baseline
# DEPENDENCIES : see 00_setup.R
# =============================================================================

source(here::here("R", "00_setup.R"))

ANALYSIS_FROM <- lubridate::floor_date(Sys.Date(), "year") - lubridate::years(3)

con <- db_connect()
on.exit(DBI::dbDisconnect(con), add = TRUE)

requests <- DBI::dbGetQuery(con,
  "SELECT * FROM requests WHERE requested_date >= ?",
  params = list(format(ANALYSIS_FROM, "%Y-%m-%dT00:00:00"))) |>
  dplyr::as_tibble()

message(sprintf("Analysis frame: %s requests since %s",
                format(nrow(requests), big.mark = ","), ANALYSIS_FROM))

surv_df <- prep_survival_frame(requests)

# Request-type classification & exclusion (tracker task 9) --------------------
# Tag each row's service_name with a request class and drop non-responsiveness
# types (inquiries, feedback, applications, capital works, dead stubs) before
# scoring. The scorecard measures how fast the City fixes a reported problem;
# the excluded classes answer a different question and would distort
# within-category comparisons and the citywide baseline. Policy + rationale
# live in config/service_classes.R; the full mapping is written out for audit.
surv_df <- surv_df |>
  dplyr::mutate(service_class = classify_service(service_name))

class_summary <- surv_df |>
  dplyr::count(service_class, name = "rows") |>
  dplyr::arrange(dplyr::desc(rows))
message("Request-class breakdown (rows in analysis frame):")
print(as.data.frame(class_summary), row.names = FALSE)

# Auditable service_name -> class record (one row per distinct category).
service_classification <- surv_df |>
  dplyr::filter(!is.na(service_name)) |>
  dplyr::count(service_name, service_class, name = "n") |>
  dplyr::mutate(excluded = service_class %in% RESPONSIVENESS_EXCLUDED_CLASSES) |>
  dplyr::arrange(dplyr::desc(n))

excluded_n <- sum(surv_df$service_class %in% RESPONSIVENESS_EXCLUDED_CLASSES)
surv_df <- surv_df |>
  dplyr::filter(!service_class %in% RESPONSIVENESS_EXCLUDED_CLASSES)
message(sprintf(
  "Excluded %s non-responsiveness rows (%.1f%%); %s responsiveness rows retained.",
  format(excluded_n, big.mark = ","),
  100 * excluded_n / (excluded_n + nrow(surv_df)),
  format(nrow(surv_df), big.mark = ",")))

# Citywide per-category baseline ----------------------------------------------
# Built first so it can serve as the reference for the scorecard's
# distinguishable-from-citywide flag.
citywide <- surv_df |>
  dplyr::filter(!is.na(service_name)) |>
  tidyr::nest(.by = service_name) |>
  dplyr::mutate(
    n              = purrr::map_int(data, nrow),
    pct_open       = purrr::map_dbl(data, ~ mean(.x$event == 0L)),
    median_closed  = purrr::map_dbl(data, ~ stats::median(.x$t_days[.x$event == 1L])),
    km             = purrr::map(data, ~ km_median_ci(.x$t_days, .x$event)),
    km_median_days = purrr::map_dbl(km, "median"),
    km_lcl         = purrr::map_dbl(km, "lcl"),
    km_ucl         = purrr::map_dbl(km, "ucl")
  ) |>
  dplyr::select(-data, -km) |>
  dplyr::arrange(dplyr::desc(n))

# Community x category scorecard ----------------------------------------------
scorecard <- build_scorecard(surv_df, min_n = 30L) |>
  rank_within_service(citywide)

# Persist -----------------------------------------------------------------------
DBI::dbWriteTable(con, "scorecard", scorecard, overwrite = TRUE)
DBI::dbWriteTable(con, "citywide",  citywide,  overwrite = TRUE)
DBI::dbWriteTable(con, "service_class", service_classification, overwrite = TRUE)
readr_ok <- requireNamespace("readr", quietly = TRUE)
if (readr_ok) {
  readr::write_csv(scorecard, here::here("output", "scorecard_comm_x_category.csv"))
  readr::write_csv(citywide,  here::here("output", "citywide_by_category.csv"))
  readr::write_csv(service_classification,
                   here::here("output", "service_classification.csv"))
} else {
  utils::write.csv(scorecard, here::here("output", "scorecard_comm_x_category.csv"),
                   row.names = FALSE)
  utils::write.csv(citywide,  here::here("output", "citywide_by_category.csv"),
                   row.names = FALSE)
  utils::write.csv(service_classification,
                   here::here("output", "service_classification.csv"),
                   row.names = FALSE)
}

message(sprintf(
  "Scorecard built: %s category x community cells (%s scored at n >= 30)",
  format(nrow(scorecard), big.mark = ","),
  format(sum(!is.na(scorecard$km_median_days)), big.mark = ",")
))
message("Watch the backlog_gap column -- cells where KM median far exceeds ",
        "the naive median are the chronic-backlog story leads.")
