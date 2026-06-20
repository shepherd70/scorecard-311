# =============================================================================
# PROJECT      : scorecard-311
# SCRIPT       : test_trends.R
# AUTHOR       : Travis Shepherd
# DATE         : 2026-06-20
# DESCRIPTION  : Tests for the temporal-trend layer (R/fn/fn_trends.R), tracker
#                task 23. Run: Rscript tests/test_trends.R (from project root)
# LOGIC        : T1 theil_sen recovers an exact linear slope and is NA on < 2 pts
#                T2 build_temporal_trends: correct n / pct_open / KM==naive when
#                   fully observed; min_events guard yields NA KM for thin cohorts
#                T3 summarise_trend_direction: slope sign + direction label, and
#                   the min_valid_years guard drops too-short series
#                T4 build_overall_trend: one row per year; mix-robust median of
#                   category KMs is computed correctly
# DEPENDENCIES : dplyr, tidyr, purrr, lubridate, survival
# =============================================================================
suppressPackageStartupMessages({
  library(dplyr); library(tidyr); library(purrr); library(lubridate); library(survival)
})
source(file.path("R", "fn", "fn_metrics.R"))   # km_median_ci / km_median
source(file.path("R", "fn", "fn_trends.R"))

# T1 -- Theil-Sen ------------------------------------------------------------
stopifnot(abs(theil_sen(c(1, 2, 3, 4), c(2, 4, 6, 8)) - 2) < 1e-9)   # exact line
stopifnot(abs(theil_sen(c(2020, 2021, 2022), c(10, 20, 30)) - 10) < 1e-9)
stopifnot(is.na(theil_sen(1, 1)))                                     # < 2 points

# Synthetic survival frame: two categories, 3 cohort years, fully observed ----
# (event == 1 everywhere => KM median collapses to the plain median, so the
#  expected numbers are exact.) Cohort A worsens 10->20->30; B improves 30->20->10.
mk <- function(name, year, t) {
  tibble(
    service_name = name,
    requested_dt = as_datetime(sprintf("%d-06-15 12:00:00", year)),
    t_days = t, event = 1L
  )
}
df <- bind_rows(
  mk("A", 2022, rep(10, 40)), mk("A", 2023, rep(20, 40)), mk("A", 2024, rep(30, 40)),
  mk("B", 2022, rep(30, 40)), mk("B", 2023, rep(20, 40)), mk("B", 2024, rep(10, 40)),
  mk("Thin", 2024, rep(5, 10))                       # 10 closures < min_events
)

# T2 -- per-cohort metrics + min_events guard --------------------------------
tr <- build_temporal_trends(df, min_events = 30L)
a24 <- tr[tr$service_name == "A" & tr$cohort_year == 2024, ]
stopifnot(a24$n == 40, a24$n_closed == 40, abs(a24$pct_open) < 1e-9,
          abs(a24$naive_median - 30) < 1e-9,
          abs(a24$km_median_days - 30) < 1e-9,
          abs(a24$backlog_gap) < 1e-9)
thin <- tr[tr$service_name == "Thin", ]
stopifnot(nrow(thin) == 1, is.na(thin$km_median_days),   # KM withheld (thin)
          !is.na(thin$naive_median))                     # naive still reported

# T3 -- direction summary: slope sign + label, short-series guard -------------
summ <- summarise_trend_direction(tr, min_valid_years = 3L, min_n = 30L)
stopifnot(!"Thin" %in% summ$service_name)                # only 1 valid year
sa <- summ[summ$service_name == "A", ]; sb <- summ[summ$service_name == "B", ]
stopifnot(abs(sa$slope_days_per_yr - 10) < 1e-9, sa$direction == "worsening",
          abs(sa$delta_days - 20) < 1e-9, sa$km_first == 10, sa$km_last == 30)
stopifnot(abs(sb$slope_days_per_yr + 10) < 1e-9, sb$direction == "improving")
# default min_n (100) drops every cell here (each n=40) -> empty result.
# (suppressWarnings: dplyr type-probes the empty group, warning harmlessly.)
stopifnot(nrow(suppressWarnings(summarise_trend_direction(tr))) == 0)

# T4 -- overall trend: one row per year, mix-robust median of category KMs ----
ov <- build_overall_trend(df, tr)
stopifnot(nrow(ov) == 3, all(ov$cohort_year == c(2022, 2023, 2024)))
# each year: category KMs are {A, B} = {10,30},{20,20},{30,10} -> median 20 always
stopifnot(all(abs(ov$median_category_km - 20) < 1e-9))
# Thin's 2024 KM is NA, so it drops out of the median-of-category calc:
# n_categories counts only cohorts with an estimable KM (A, B) -> 2, not 3.
stopifnot(ov$n_categories[ov$cohort_year == 2024] == 2,
          ov$n_categories[ov$cohort_year == 2024] ==
            sum(!is.na(tr$km_median_days[tr$cohort_year == 2024])))

cat("ALL TREND TESTS PASSED\n")
