# =============================================================================
# PROJECT      : scorecard-311
# SCRIPT       : 12_resolution_changepoint.R
# AUTHOR       : Travis Shepherd
# DATE         : 2026-07-07
# DESCRIPTION  : The "mayor/council" question, done honestly (tracker task 30b).
#                Rather than a confounded era dummy in the predictive model, this
#                is a separate interrupted-time-series (ITS): a monthly citywide
#                resolution-rate series over 2016->, with a level + slope change
#                estimated at the October-2021 municipal election.
# LOGIC        : 1. Full-history responsiveness frame (same scope as 07_trends).
#                2. monthly_resolution_series(): per request-month, the KM-
#                   estimated share resolved within 90 days (immature/thin months
#                   dropped so censoring doesn't bias the series).
#                3. fit_changepoint_its(): segmented regression -- trend + step
#                   (post-election) + slope-change + seasonality + a COVID term.
#                4. Persist the series and the coefficient table.
# CAVEAT       : DESCRIPTIVE, not causal. The acute-COVID window sits ENTIRELY in
#                the pre-election period, so the step/slope at the transition
#                cannot be cleanly attributed to the change of administration --
#                it is "change associated with the transition", read with the
#                COVID adjustment and this caveat in hand. OLS SEs ignore residual
#                autocorrelation (a HAC estimator would add a dependency; kept
#                base-R by the project's minimal-deps ethos) -- treat CIs as
#                approximate.
# DEPENDENCIES : see 00_setup.R (must run 02_ingest_requests.R first)
# =============================================================================

source(here::here("R", "00_setup.R"))

TREND_FROM <- as.Date("2016-01-01")   # full ingested history, as in 07_trends.R
HORIZON    <- 90L                     # resolution-rate horizon for the series

con <- db_connect()
on.exit(DBI::dbDisconnect(con), add = TRUE)

requests <- DBI::dbGetQuery(con,
  "SELECT request_id, requested_date, updated_date, closed_date, status, service_name
     FROM requests WHERE requested_date >= ?",
  params = list(format(TREND_FROM, "%Y-%m-%dT00:00:00"))) |>
  dplyr::as_tibble()

message(sprintf("Change-point frame: %s requests since %s",
                format(nrow(requests), big.mark = ","), TREND_FROM))

# Snapshot = the whole-store censoring instant (as prep_survival_frame derives it),
# needed to judge which recent months have enough follow-up to be mature.
surv_df  <- prep_survival_frame(requests)
snapshot <- max(c(surv_df$updated_dt, surv_df$closed_dt), na.rm = TRUE)

# Same responsiveness scope as 03/07 (drop non-responsiveness + winter restriction),
# plus the '311 Contact Us' drop used by the predictive model, so the series
# measures genuine field-response resolution.
surv_df <- surv_df |>
  dplyr::mutate(service_class = classify_service(service_name)) |>
  dplyr::filter(!service_class %in% RESPONSIVENESS_EXCLUDED_CLASSES,
                !is.na(service_name), service_name != "311 Contact Us")
seasonal_names <- {
  s <- detect_winter_seasonal(surv_df); s$service_name[s$is_winter_seasonal]
}
surv_df <- restrict_to_winter(surv_df, seasonal_names)
message(sprintf("Responsiveness frame after scope/seasonal: %s rows.",
                format(nrow(surv_df), big.mark = ",")))

# Monthly resolved-within-90-days series + segmented-regression change-point ----
resolution_changepoint_series <- monthly_resolution_series(
  surv_df, snapshot = snapshot, horizon = HORIZON)
message(sprintf("Monthly series: %d mature months, %s to %s.",
                nrow(resolution_changepoint_series),
                min(resolution_changepoint_series$cohort_month),
                max(resolution_changepoint_series$cohort_month)))

resolution_changepoint <- fit_changepoint_its(resolution_changepoint_series) |>
  dplyr::mutate(horizon_days = HORIZON,
                election = format(ELECTION_DATE, "%Y-%m-%d"), .before = 1)

# Persist ----------------------------------------------------------------------
DBI::dbWriteTable(con, "resolution_changepoint", resolution_changepoint, overwrite = TRUE)
DBI::dbWriteTable(con, "resolution_changepoint_series", resolution_changepoint_series, overwrite = TRUE)
if (requireNamespace("readr", quietly = TRUE)) {
  readr::write_csv(resolution_changepoint,        here::here("output", "resolution_changepoint.csv"))
  readr::write_csv(resolution_changepoint_series, here::here("output", "resolution_changepoint_series.csv"))
} else {
  utils::write.csv(resolution_changepoint,        here::here("output", "resolution_changepoint.csv"),        row.names = FALSE)
  utils::write.csv(resolution_changepoint_series, here::here("output", "resolution_changepoint_series.csv"), row.names = FALSE)
}

# Report -----------------------------------------------------------------------
step  <- resolution_changepoint[resolution_changepoint$term == "post", ]
slope <- resolution_changepoint[resolution_changepoint$term == "months_since_post", ]
message(sprintf(
  "Level change at Oct-2021 (post): %+.3f [%.3f, %.3f] in P(resolved<=90d).",
  step$estimate, step$conf_low, step$conf_high))
message(sprintf(
  "Slope change (months_since_post): %+.4f/month [%.4f, %.4f].",
  slope$estimate, slope$conf_low, slope$conf_high))
message("DESCRIPTIVE only -- COVID sits in the pre-election period; read with the ",
        "covid term and the caveat in the script header.")
