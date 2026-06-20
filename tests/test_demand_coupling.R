# =============================================================================
# PROJECT      : scorecard-311
# SCRIPT       : test_demand_coupling.R
# AUTHOR       : Travis Shepherd
# DATE         : 2026-06-20
# DESCRIPTION  : Tests for the demand-responsiveness coupling layer
#                (R/fn/fn_demand_coupling.R), tracker task 24.
#                Run: Rscript tests/test_demand_coupling.R (from project root)
# LOGIC        : T1 build_monthly_load: inflow/KM per month; immaturity guard
#                   drops too-recent months; thin-cohort guard withholds KM
#                T2 test_load_coupling: per-category Spearman sign (+1 / -1 on
#                   constructed monotone fixtures); min_periods drops short series
#                T3 pooled read returns a finite one-row summary
# DEPENDENCIES : dplyr, tidyr, purrr, lubridate, survival
# =============================================================================
suppressPackageStartupMessages({
  library(dplyr); library(tidyr); library(purrr); library(lubridate); library(survival)
})
source(file.path("R", "fn", "fn_metrics.R"))            # km_median
source(file.path("R", "fn", "fn_demand_coupling.R"))

snapshot <- as_datetime("2025-12-31 23:59:59")
ym18 <- format(seq(as.Date("2024-01-01"), by = "month", length.out = 18), "%Y-%m")

# n rows in month `ym` for category `name`, all closed at t days ---------------
mk <- function(name, ym, n, t) {
  tibble(service_name = name,
         requested_dt = as_datetime(paste0(ym, "-15 12:00:00")),
         t_days = rep(as.numeric(t), n), event = 1L)
}

df <- bind_rows(
  # "Load": inflow rises with month AND so does resolution time -> rho = +1
  purrr::list_rbind(purrr::imap(ym18, ~ mk("Load", .x, 20L + .y, 10L + .y))),
  # "Neg": inflow rises but resolution time falls -> rho = -1
  purrr::list_rbind(purrr::imap(ym18, ~ mk("Neg", .x, 20L + .y, 30L - .y))),
  # "Short": only 10 eligible months -> dropped by min_periods
  purrr::list_rbind(purrr::imap(ym18[1:10], ~ mk("Short", .x, 25L, 12L))),
  # "Guard": a thin month (KM withheld), a healthy month, an immature month
  mk("Guard", "2024-06", 10L, 10L),                 # 10 closures < min_events=20
  mk("Guard", "2024-07", 25L, 10L),                 # healthy
  mk("Guard", "2025-12", 25L, 10L)                  # follow-up < 90d -> dropped
)

# T1 -- build_monthly_load guards --------------------------------------------
monthly <- build_monthly_load(df, snapshot, min_events = 20L, min_followup_days = 90L)
stopifnot(!any(monthly$cohort_month == "2025-12"))          # immature month dropped
g6 <- monthly[monthly$service_name == "Guard" & monthly$cohort_month == "2024-06", ]
g7 <- monthly[monthly$service_name == "Guard" & monthly$cohort_month == "2024-07", ]
stopifnot(nrow(g6) == 1, is.na(g6$km_median_days),          # thin -> KM withheld
          g6$inflow == 10,
          nrow(g7) == 1, abs(g7$km_median_days - 10) < 1e-9) # healthy -> KM = 10
# Load month checks: inflow 21..38, KM 11..28
load_jan <- monthly[monthly$service_name == "Load" & monthly$cohort_month == "2024-01", ]
stopifnot(load_jan$inflow == 21, abs(load_jan$km_median_days - 11) < 1e-9)

# T2 -- per-category coupling sign + min_periods guard ------------------------
res <- test_load_coupling(monthly, min_periods = 18L)
pc <- res$per_category
stopifnot(!"Short" %in% pc$service_name, !"Guard" %in% pc$service_name)
rho <- setNames(pc$rho, pc$service_name)
stopifnot(abs(rho[["Load"]] - 1) < 1e-9, abs(rho[["Neg"]] + 1) < 1e-9)
stopifnot(setNames(pc$n_months, pc$service_name)[["Load"]] == 18)

# T3 -- pooled read: one finite row, both categories counted -----------------
stopifnot(nrow(res$pooled) == 1, res$pooled$n_categories == 2,
          is.finite(res$pooled$spearman_rho))

cat("ALL DEMAND-COUPLING TESTS PASSED\n")
