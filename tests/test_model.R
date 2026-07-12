# =============================================================================
# PROJECT      : scorecard-311
# SCRIPT       : test_model.R
# AUTHOR       : Travis Shepherd
# DATE         : 2026-07-07
# DESCRIPTION  : Predictive-layer tests on synthetic censored data with known
#                answers. No database needed. Run: Rscript tests/test_model.R
# LOGIC        : T1 km_resolved_by == empirical CDF when nothing is censored;
#                   NA-safe on empty / all-censored input
#                T2 AFT closed-form horizon probs are in [0,1], monotone in H,
#                   and self-consistent with the predicted median (S(median)~0.5)
#                T3 build_model_frame is leakage-safe (no target-derived predictor
#                   columns), drops '311 Contact Us', and yields a valid target
#                T4 AFT recovers a planted 2x slowdown as a time ratio ~ 2
#                T5 the ITS change-point recovers a planted level step
# DEPENDENCIES : dplyr, tidyr, purrr, lubridate, survival
# =============================================================================
suppressPackageStartupMessages({library(dplyr); library(tidyr); library(purrr)
  library(lubridate); library(survival)})
source(file.path("config", "column_map.R"))
source(file.path("config", "service_classes.R"))
source(file.path("config", "seasonal.R"))
source(file.path("R", "fn", "fn_metrics.R"))
source(file.path("R", "fn", "fn_model.R"))

# -- T1: KM resolved-by-horizon vs empirical CDF (no censoring) ----------------
set.seed(42)
t1 <- rexp(1000, 1 / 20)
stopifnot(abs(km_resolved_by(t1, rep(1L, 1000), 30) - mean(t1 <= 30)) < 1e-6,
          is.na(km_resolved_by(numeric(0), integer(0), 30)),
          is.na(km_resolved_by(c(5, 9), c(0L, 0L), 30)))   # all censored -> NA
p <- vapply(c(7, 30, 90, 180), function(h) km_resolved_by(t1, rep(1L, 1000), h), numeric(1))
stopifnot(all(diff(p) >= 0), all(p >= 0 & p <= 1))          # monotone in horizon

# -- Build a synthetic requests frame with a PLANTED 2x slowdown for group B ---
set.seed(311)
n     <- 1600
comms <- c("ACADIA", "BOWNESS", "CRESCENT HEIGHTS", "MISSION")
grp   <- sample(c("A_Service", "B_Service"), n, TRUE)
mu    <- ifelse(grp == "B_Service", log(20), log(10))        # B ~ 2x A
ttrue <- exp(mu + rnorm(n, 0, 0.5))                          # lognormal times
cens  <- 60                                                  # right-censor at 60d
event <- as.integer(ttrue <= cens)
tobs  <- pmin(ttrue, cens)
req_start <- as_datetime("2024-01-01")
reqd  <- req_start + days(sample(0:600, n, TRUE))            # spans 2024-2025
req <- tibble(
  request_id     = as.character(seq_len(n)),
  requested_date = format(reqd, "%Y-%m-%dT%H:%M:%S"),
  updated_date   = format(req_start + days(760), "%Y-%m-%dT%H:%M:%S"),
  closed_date    = if_else(event == 1L,
                     format(reqd + days(round(tobs)), "%Y-%m-%dT%H:%M:%S"),
                     NA_character_),
  status       = if_else(event == 1L, "Closed", "Open"),
  source       = sample(c("App", "Phone"), n, TRUE),
  service_name = grp,
  agency       = "Roads",
  comm_code    = comms[match(NA, comms)],                    # placeholder, set below
  comm_name    = sample(comms, n, TRUE),
  longitude    = NA_real_, latitude = NA_real_)
req$comm_code <- req$comm_name                               # 1:1 code=name for the test
# A few '311 Contact Us' rows that must be dropped by the frame builder.
contact <- req[1:20, ] |> mutate(request_id = paste0("c", 1:20),
                                 service_name = "311 Contact Us")
req <- bind_rows(req, contact)

# Exogenous overlays (so context columns vary -- avoids singular design).
equity     <- tibble(comm_name = comms, equity_score = c(45, 60, 52, 80))
households <- tibble(comm_code = comms,
                     req_per_1k_hh_yr = c(0.6, 0.8, 0.7, 1.1),
                     avg_hh_size = c(2.4, 2.1, 2.0, 1.8))
spatial    <- tibble(comm_code = comms, lon = c(-114.0, -114.2, -114.05, -114.07),
                     lat = c(51.0, 51.09, 51.06, 51.03))

# -- T3: leakage-safe frame, contact-us dropped, valid target ------------------
frame <- build_model_frame(req, equity = equity, households = households,
                           spatial = spatial)
banned <- setdiff(LEAKAGE_COLS, c("t_days", "event"))
stopifnot(length(intersect(banned, names(frame))) == 0,   # no leakage predictors
          !("311 Contact Us" %in% frame$service_name),    # contact-us dropped
          all(frame$event %in% c(0L, 1L)),
          all(frame$t_model > 0),
          nrow(frame) == n,                                # exactly the 1600 kept
          !any(is.na(frame$equity_score)))                # context imputed

# -- T4: AFT recovers the planted 2x time ratio --------------------------------
aft <- fit_aft(frame, "lognormal")
tr  <- exp(coef(aft)[["service_nameB_Service"]])          # B vs A time ratio
stopifnot(tr > 1.6, tr < 2.5)                             # planted 2.0

# -- T2: horizon probs in [0,1], monotone, self-consistent with the median -----
row  <- frame[1, ]
hp   <- horizon_probs_aft(aft, frame[1:50, ])
stopifnot(all(hp >= 0 & hp <= 1),
          all(hp[, "p_le_7"] <= hp[, "p_le_30"]),
          all(hp[, "p_le_30"] <= hp[, "p_le_90"]),
          all(hp[, "p_le_90"] <= hp[, "p_le_180"]))
med  <- aft_median(aft, row)
smed <- aft_survival(aft, row, med)[1, 1]                 # S(median) must be ~0.5
stopifnot(abs(smed - 0.5) < 0.02)

# -- T5: ITS change-point recovers a planted level step ------------------------
set.seed(7)
K  <- 60L; ti <- 0:(K - 1L); post <- as.integer(ti >= 30L)
series <- tibble(
  p_resolved_km    = 0.5 + 0.10 * post + rnorm(K, 0, 0.01),   # planted +0.10 step
  time_index       = ti,
  post             = post,
  months_since_post = ifelse(post == 1L, ti - 30L, 0L),
  covid            = as.integer(ti < 6L),
  m_sin            = sinpi(2 * (ti %% 12L) / 12),
  m_cos            = cospi(2 * (ti %% 12L) / 12))
its  <- fit_changepoint_its(series)
step <- its[its$term == "post", ]
stopifnot(abs(step$estimate - 0.10) < 0.05, step$p_value < 0.05)

cat("ALL RESOLUTION-MODEL TESTS PASSED\n")
