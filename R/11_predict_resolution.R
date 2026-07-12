# =============================================================================
# PROJECT      : scorecard-311
# SCRIPT       : 11_predict_resolution.R
# AUTHOR       : Travis Shepherd
# DATE         : 2026-07-07
# DESCRIPTION  : Predictive resolution-time model (tracker task 30). Fits
#                survival regressions on the per-request frame and publishes, per
#                service_name x community x season, the probability a request is
#                resolved within 7/30/90/180 days -- the honest, censoring-aware
#                answer to "how long will this take", plus interpretable per-factor
#                effect sizes and an out-of-time validation of both models.
# LOGIC        : 1. Read the 3-year cross-sectional frame (as in 03) + exogenous
#                   overlays (equity, households, centroids).
#                2. build_model_frame(): leakage-safe (t_days,event) + features.
#                3. Select the AFT distribution by AIC on a sample; fit the AFT
#                   (publishes horizon probabilities) and the category-stratified
#                   Cox (hazard ratios + concordance cross-check).
#                4. Out-of-time split (train = earlier years, test = latest year):
#                   Harrell's C + calibration at 90 days.
#                5. Persist resolution_predictions / _effects / _model_eval /
#                   _calibration to SQLite + output/*.csv.
# CAVEAT       : Mayor/council is NOT a covariate (confounded with time + COVID);
#                the political question is the separate 12_resolution_changepoint.R.
#                '311 Contact Us' is dropped as a non-closing contact log.
# DEPENDENCIES : see 00_setup.R (must run 02_ingest_requests.R + 03/04/06/10 first
#                for the requests table and the exogenous overlay tables)
# =============================================================================

source(here::here("R", "00_setup.R"))

ANALYSIS_FROM <- lubridate::floor_date(Sys.Date(), "year") - lubridate::years(3)

con <- db_connect()
on.exit(DBI::dbDisconnect(con), add = TRUE)

requests <- DBI::dbGetQuery(con,
  "SELECT * FROM requests WHERE requested_date >= ?",
  params = list(format(ANALYSIS_FROM, "%Y-%m-%dT00:00:00"))) |>
  dplyr::as_tibble()

# Exogenous overlays (leakage-safe context); NULL-guarded so the script still
# runs on a store that predates the equity/household/spatial layers.
read_opt <- function(sql) tryCatch(
  dplyr::as_tibble(DBI::dbGetQuery(con, sql)), error = function(e) NULL)
equity     <- read_opt("SELECT comm_name, equity_score FROM equity_index")
households <- read_opt("SELECT comm_code, req_per_1k_hh_yr, avg_hh_size FROM community_households")
spatial    <- read_opt("SELECT comm_code, lon, lat FROM spatial_communities")

message(sprintf("Analysis frame: %s requests since %s",
                format(nrow(requests), big.mark = ","), ANALYSIS_FROM))

frame <- build_model_frame(requests, equity = equity, households = households,
                           spatial = spatial)
message(sprintf("Model frame: %s responsiveness requests, %d categories, %d communities.",
                format(nrow(frame), big.mark = ","),
                dplyr::n_distinct(frame$service_name),
                dplyr::n_distinct(frame$comm_name)))

# Out-of-time split: hold out the latest request-year to test generalization to
# future requests (random CV would leak the time trend). Fall back to an 80/20
# random split if the frame spans a single year.
test_year <- max(frame$req_year, na.rm = TRUE)
if (sum(frame$req_year < test_year) >= 1000L) {
  train <- dplyr::filter(frame, req_year <  test_year)
  test  <- dplyr::filter(frame, req_year == test_year)
  split_desc <- sprintf("out-of-time (train < %d, test == %d)", test_year, test_year)
} else {
  set.seed(311)
  idx   <- sample(nrow(frame), floor(0.8 * nrow(frame)))
  train <- frame[idx, ]; test <- frame[-idx, ]
  split_desc <- "random 80/20 (single-year frame)"
}
# Guard predict() against factor levels unseen in training.
test <- test |>
  dplyr::filter(service_name %in% levels(droplevels(train$service_name)),
                source       %in% levels(droplevels(train$source)))
train$service_name <- droplevels(train$service_name)
train$source       <- droplevels(train$source)
message(sprintf("Validation split: %s -- train %s / test %s.", split_desc,
                format(nrow(train), big.mark = ","), format(nrow(test), big.mark = ",")))

# AFT distribution selection by AIC on a sample (the full-size fit is expensive;
# selection on ~150k rows is ample to rank three distributions).
set.seed(311)
samp  <- frame[sample(nrow(frame), min(150000L, nrow(frame))), ]
dists <- c("lognormal", "loglogistic", "weibull")
aic   <- vapply(dists, function(d)
  tryCatch(stats::AIC(fit_aft(samp, d)), error = function(e) NA_real_), numeric(1))
best_dist <- dists[which.min(aic)]
message("AFT AIC (sample): ",
        paste(sprintf("%s=%.0f", dists, aic), collapse = "  "),
        "  -> selected ", best_dist)

# Publication fits (full frame) + evaluation fits (train only) -----------------
message("Fitting AFT + Cox (this can take several minutes on the full frame)...")
aft_full <- fit_aft(frame, best_dist)
cox_full <- fit_cox(frame)
aft_tr   <- fit_aft(train, best_dist)
cox_tr   <- fit_cox(train)

# Per-request horizon probabilities, aggregated to service x community x season.
hp <- horizon_probs_aft(aft_full, frame)
pred_rows <- dplyr::bind_cols(
  dplyr::select(frame, service_name, comm_name, season_scope, t_days, event),
  dplyr::as_tibble(hp),
  pred_median_days = aft_median(aft_full, frame))

resolution_predictions <- pred_rows |>
  tidyr::nest(.by = c(service_name, comm_name, season_scope)) |>
  dplyr::mutate(metrics = purrr::map(data, function(d) {
    n <- nrow(d)
    dplyr::tibble(
      n                = n,
      p_le_7           = mean(d$p_le_7),
      p_le_30          = mean(d$p_le_30),
      p_le_90          = mean(d$p_le_90),
      p_le_180         = mean(d$p_le_180),
      pred_median_days = stats::median(d$pred_median_days),
      observed_km_90   = if (n >= 30L) km_resolved_by(d$t_days, d$event, 90) else NA_real_
    )
  })) |>
  dplyr::select(-data) |>
  tidyr::unnest(metrics) |>
  dplyr::mutate(service_name = as.character(service_name)) |>
  dplyr::arrange(dplyr::desc(n))

# Interpretable effect sizes: Cox hazard ratios + AFT time ratios --------------
cox_sm <- summary(cox_full)$coefficients
cox_ci <- stats::confint(cox_full)
effects_cox <- dplyr::tibble(
  model = "cox", ratio_type = "hazard_ratio", term = rownames(cox_sm),
  ratio = exp(cox_sm[, "coef"]),
  conf_low = exp(cox_ci[, 1]), conf_high = exp(cox_ci[, 2]),
  p_value = cox_sm[, "Pr(>|z|)"])
aft_co <- summary(aft_full)$table
aft_ci <- suppressMessages(stats::confint(aft_full))
keep   <- intersect(rownames(aft_co), rownames(aft_ci))
effects_aft <- dplyr::tibble(
  model = "aft", ratio_type = "time_ratio", term = keep,
  ratio = exp(aft_co[keep, "Value"]),
  conf_low = exp(aft_ci[keep, 1]), conf_high = exp(aft_ci[keep, 2]),
  p_value = aft_co[keep, "p"])
# Cox HR > 1 = faster closure; AFT time ratio > 1 = longer wait. Kept side by side.
resolution_effects <- dplyr::bind_rows(effects_cox, effects_aft)

# Out-of-time validation: concordance + 90-day calibration ---------------------
eta_test <- aft_lp(aft_tr, test)   # aliased-safe (predict lp NAs out on NA coefs)
c_aft <- harrell_c(test$t_days, test$event, -eta_test)     # -eta: higher = sooner
c_cox <- harrell_c(test$t_days, test$event,
                   as.numeric(stats::predict(cox_tr, newdata = test, type = "lp")))
resolution_model_eval <- dplyr::tibble(
  model       = c("aft", "cox"),
  dist        = c(best_dist, "cox_ph"),
  metric      = "harrell_c",
  value       = c(c_aft, c_cox),
  n_train     = nrow(train),
  n_test      = nrow(test),
  split       = split_desc)
message(sprintf("Out-of-time Harrell's C -- AFT %.3f / Cox %.3f (n_test %s).",
                c_aft, c_cox, format(nrow(test), big.mark = ",")))

p90_test <- horizon_probs_aft(aft_tr, test)[, "p_le_90"]
resolution_calibration <- calibration_table(p90_test, test$t_days, test$event, 90) |>
  dplyr::mutate(model = "aft", horizon = 90L, .before = 1)

# Persist ----------------------------------------------------------------------
DBI::dbWriteTable(con, "resolution_predictions", resolution_predictions, overwrite = TRUE)
DBI::dbWriteTable(con, "resolution_effects",     resolution_effects,     overwrite = TRUE)
DBI::dbWriteTable(con, "resolution_model_eval",  resolution_model_eval,  overwrite = TRUE)
DBI::dbWriteTable(con, "resolution_calibration", resolution_calibration, overwrite = TRUE)
if (requireNamespace("readr", quietly = TRUE)) {
  readr::write_csv(resolution_predictions, here::here("output", "resolution_predictions.csv"))
  readr::write_csv(resolution_effects,     here::here("output", "resolution_effects.csv"))
  readr::write_csv(resolution_model_eval,  here::here("output", "resolution_model_eval.csv"))
  readr::write_csv(resolution_calibration, here::here("output", "resolution_calibration.csv"))
} else {
  utils::write.csv(resolution_predictions, here::here("output", "resolution_predictions.csv"), row.names = FALSE)
  utils::write.csv(resolution_effects,     here::here("output", "resolution_effects.csv"),     row.names = FALSE)
  utils::write.csv(resolution_model_eval,  here::here("output", "resolution_model_eval.csv"),  row.names = FALSE)
  utils::write.csv(resolution_calibration, here::here("output", "resolution_calibration.csv"), row.names = FALSE)
}

message(sprintf(
  "Resolution model built: %s service x community x season segments predicted.",
  format(nrow(resolution_predictions), big.mark = ",")))
message("Read resolution_predictions.p_le_90 for the headline 'closed within 90 days' probability.")
