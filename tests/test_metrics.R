# =============================================================================
# PROJECT      : scorecard-311
# SCRIPT       : test_metrics.R
# AUTHOR       : Travis Shepherd
# DATE         : 2026-06-12
# DESCRIPTION  : Metric-layer tests on synthetic censored data with known
#                answers. Run: Rscript tests/test_metrics.R (from project root)
# LOGIC        : T1 km_median == plain median when nothing is censored
#                T2 under censoring, KM > naive and recovers the true median;
#                   km_median_ci brackets the median, all-NA on empty input
#                T3 majority-open group returns NA, no crash
#                T4 end-to-end frame -> scorecard invariants (error rows
#                   dropped, proportions in [0,1], backlog_gap >= 0)
#                T5 citywide reference adds a logical distinguishable flag
# DEPENDENCIES : dplyr, tidyr, purrr, lubridate, survival
# =============================================================================
suppressPackageStartupMessages({library(dplyr); library(tidyr); library(purrr)
  library(lubridate); library(survival)})
source(file.path("config", "column_map.R"))
source(file.path("R", "fn", "fn_metrics.R"))

set.seed(42)
t1 <- rexp(500, 1/10)
stopifnot(isTRUE(all.equal(km_median(t1, rep(1L, 500)), median(t1))))

t2 <- rexp(2000, 1/10); event <- as.integer(t2 <= 8); tobs <- pmin(t2, 8)
km2 <- km_median(tobs, event); nv2 <- median(tobs[event == 1])
stopifnot(km2 > nv2, abs(km2 - 10 * log(2)) < 1)  # near true median 6.93

kmci <- km_median_ci(tobs, event)
stopifnot(kmci[["lcl"]] <= kmci[["median"]], kmci[["median"]] <= kmci[["ucl"]],
          all(is.na(km_median_ci(numeric(0), integer(0)))))

stopifnot(is.na(km_median(c(rep(1, 10), rep(50, 40)),
                          c(rep(1L, 10), rep(0L, 40)))))

set.seed(7); n <- 600
req <- tibble(
  request_id = as.character(1:n),
  requested_date = format(as_datetime("2025-01-01") + days(sample(0:300, n, TRUE)),
                          "%Y-%m-%dT%H:%M:%S"),
  updated_date = "2026-01-01T00:00:00", closed_date = NA_character_,
  status = sample(c("CLOSED", "OPEN"), n, TRUE, prob = c(.8, .2)),
  source = "test", service_name = sample(c("Pothole", "Snow_Ice"), n, TRUE),
  agency = "Roads", comm_code = NA_character_,
  comm_name = sample(c("ACADIA", "BOWNESS", "CRESCENT HEIGHTS"), n, TRUE),
  longitude = NA_real_, latitude = NA_real_)
ci <- req$status == "CLOSED"
req$closed_date[ci] <- format(
  as_datetime(req$requested_date[ci]) + days(sample(1:30, sum(ci), TRUE)),
  "%Y-%m-%dT%H:%M:%S")
req$closed_date[1:3] <- "2024-01-01T00:00:00"; req$status[1:3] <- "CLOSED"

sf <- prep_survival_frame(req)
sc <- build_scorecard(sf, min_n = 30L) |> rank_within_service()
stopifnot(nrow(sf) == n - 3,
          all(c("km_lcl", "km_ucl") %in% names(sc)),
          all(sc$km_lcl <= sc$km_median_days, na.rm = TRUE),
          all(sc$km_median_days <= sc$km_ucl, na.rm = TRUE),
          all(sc$pct_open >= 0 & sc$pct_open <= 1),
          all(sc$km_pctile >= 0 & sc$km_pctile <= 1, na.rm = TRUE),
          all(sc$backlog_gap >= -1e-9, na.rm = TRUE))

cw <- sf |> filter(!is.na(service_name)) |> nest(.by = service_name) |>
  mutate(km = map(data, ~ km_median_ci(.x$t_days, .x$event)),
         km_median_days = map_dbl(km, "median")) |> select(-data, -km)
scf <- build_scorecard(sf, min_n = 30L) |> rank_within_service(cw)
stopifnot("distinguishable_from_citywide" %in% names(scf),
          is.logical(scf$distinguishable_from_citywide))
cat("ALL METRIC-LAYER TESTS PASSED\n")
