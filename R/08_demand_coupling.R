# =============================================================================
# PROJECT      : scorecard-311
# SCRIPT       : 08_demand_coupling.R
# AUTHOR       : Travis Shepherd
# DATE         : 2026-06-20
# DESCRIPTION  : Demand-responsiveness coupling layer (tracker task 24). Tests
#                whether, within a category, months of higher request inflow
#                resolve slower -- does the City slow down when busy? Reads the
#                request store directly (same 3-year frame and responsiveness
#                scope as 03_build_metrics.R).
# LOGIC        : 1. Read the 3-year analysis frame; prep_survival_frame().
#                2. Same scope as 03: classify_service() exclusion + winter-only.
#                3. build_monthly_load(): inflow + cohort KM median per month,
#                   with immaturity and thin-cohort guards.
#                4. test_load_coupling(): per-category Spearman + pooled read.
# DEPENDENCIES : see 00_setup.R (must run 02_ingest_requests.R first)
# =============================================================================

source(here::here("R", "00_setup.R"))

ANALYSIS_FROM <- lubridate::floor_date(Sys.Date(), "year") - lubridate::years(3)

con <- db_connect()
on.exit(DBI::dbDisconnect(con), add = TRUE)

requests <- DBI::dbGetQuery(con,
  "SELECT request_id, requested_date, updated_date, closed_date, status, service_name
     FROM requests WHERE requested_date >= ?",
  params = list(format(ANALYSIS_FROM, "%Y-%m-%dT00:00:00"))) |>
  dplyr::as_tibble()

message(sprintf("Coupling frame: %s requests since %s",
                format(nrow(requests), big.mark = ","), ANALYSIS_FROM))

surv_df  <- prep_survival_frame(requests)
snapshot <- max(c(surv_df$updated_dt, surv_df$closed_dt), na.rm = TRUE)

# Same responsiveness scope as 03_build_metrics.R -----------------------------
surv_df <- surv_df |>
  dplyr::mutate(service_class = classify_service(service_name)) |>
  dplyr::filter(!service_class %in% RESPONSIVENESS_EXCLUDED_CLASSES)
seasonality    <- detect_winter_seasonal(surv_df)
seasonal_names <- seasonality$service_name[seasonality$is_winter_seasonal]
surv_df        <- restrict_to_winter(surv_df, seasonal_names)

# Monthly load + cohort resolution --------------------------------------------
monthly <- build_monthly_load(surv_df, snapshot,
                              min_events = 20L, min_followup_days = 90L)
res <- test_load_coupling(monthly, min_periods = 18L)

# Report -----------------------------------------------------------------------
cov <- res$coverage
message(sprintf(
  "Snapshot %s. Eligible category-months: %s; categories tested (>= 18 months): %d.",
  format(snapshot, "%Y-%m-%d"),
  format(cov$eligible_months, big.mark = ","), cov$categories_tested))

cat("\n=== Pooled coupling (km_pctile ~ inflow_pctile, within category) ===\n")
print(as.data.frame(res$pooled), row.names = FALSE)
cat("Interpretation: positive rho / slope => busier months resolve slower",
    "(the City slows under load).\n")

pc <- res$per_category
cat(sprintf("\n=== Per-category Spearman (inflow vs KM median), %d categories ===\n",
            nrow(pc)))
cat(sprintf("  median rho: %.3f | %% positive (slows under load): %.0f%%\n",
            stats::median(pc$rho), 100 * mean(pc$rho > 0)))
cat("  strongest load-sensitivity (most positive rho):\n")
print(as.data.frame(utils::head(pc, 6)), row.names = FALSE)
cat("  most negative (resolves faster when busier):\n")
print(as.data.frame(utils::tail(pc, 6)), row.names = FALSE)

# One-row headline summary (for the dashboard value boxes; the pooled rho is not
# recoverable from the per-category table alone).
demand_coupling_overall <- res$pooled |>
  dplyr::mutate(median_rho   = stats::median(pc$rho),
                pct_positive = mean(pc$rho > 0))

# Persist -----------------------------------------------------------------------
DBI::dbWriteTable(con, "demand_coupling",         pc,                      overwrite = TRUE)
DBI::dbWriteTable(con, "demand_coupling_monthly", res$monthly,             overwrite = TRUE)
DBI::dbWriteTable(con, "demand_coupling_overall", demand_coupling_overall, overwrite = TRUE)
if (requireNamespace("readr", quietly = TRUE)) {
  readr::write_csv(pc,                      here::here("output", "demand_coupling_by_category.csv"))
  readr::write_csv(res$monthly,            here::here("output", "demand_coupling_monthly.csv"))
  readr::write_csv(demand_coupling_overall, here::here("output", "demand_coupling_overall.csv"))
} else {
  utils::write.csv(pc,                      here::here("output", "demand_coupling_by_category.csv"), row.names = FALSE)
  utils::write.csv(res$monthly,            here::here("output", "demand_coupling_monthly.csv"),     row.names = FALSE)
  utils::write.csv(demand_coupling_overall, here::here("output", "demand_coupling_overall.csv"),    row.names = FALSE)
}
message("\nWrote demand_coupling + demand_coupling_monthly + demand_coupling_overall.")
