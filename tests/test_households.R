# =============================================================================
# PROJECT      : scorecard-311
# SCRIPT       : test_households.R
# AUTHOR       : Travis Shepherd
# DATE         : 2026-06-20
# DESCRIPTION  : Tests for the per-household normalization layer
#                (R/fn/fn_households.R), tracker task 10.
#                Run: Rscript tests/test_households.R (from project root)
# LOGIC        : T1 build_household_crosswalk cleans codes (case/whitespace),
#                   aggregates duplicate codes, household-weighted avg size
#                T2 build_community_demand rate math + annualization
#                T3 NA-safety: zero households and unmatched communities get
#                   has_households FALSE and a NA rate (no divide-by-zero)
#                T4 reliable_base flags only a sufficient household base
# DEPENDENCIES : dplyr
# =============================================================================
suppressPackageStartupMessages(library(dplyr))
source(file.path("config", "column_map.R"))
source(file.path("R", "fn", "fn_socrata.R"))   # build_soql_url (not exercised here)
source(file.path("R", "fn", "fn_households.R"))

# T1 -- crosswalk cleaning + duplicate-code aggregation -----------------------
raw <- data.frame(
  community_code           = c("abc ", "ABC", "xyz", " qrs"),
  community_name           = c("Alpha", "Alpha", "Exes", "Queues"),
  total_private_households = c("100", "200", "500", "0"),
  avg_household_size       = c("2.0", "3.0", "2.5", "0"),
  stringsAsFactors = FALSE)
cw <- build_household_crosswalk(raw)
stopifnot(nrow(cw) == 3L,                                   # abc+ABC merged
          all(cw$comm_code %in% c("ABC", "XYZ", "QRS")))
abc <- cw[cw$comm_code == "ABC", ]
stopifnot(abc$households == 300,                            # 100 + 200
          abs(abc$avg_hh_size - (2*100 + 3*200) / 300) < 1e-9,  # hh-weighted
          unique(cw$households_currency) == "2021")

# T2/T3/T4 -- demand rate, annualization, NA-safety, reliability flag ---------
counts <- tibble(
  comm_code  = c("abc", "xyz", "qrs", "zzz"),               # zzz: no household row
  comm_name  = c("Alpha", "Exes", "Queues", "Zed"),
  n_requests = c(3000, 250, 50, 99))
dem <- build_community_demand(counts, cw, frame_years = 2)
g <- function(cc) dem[dem$comm_code == cc, ]

# ABC: hh 300, has base but < 500 -> not reliable; rate = 1000*3000/300/2 = 5000
stopifnot(g("ABC")$has_households, isFALSE(g("ABC")$reliable_base),
          abs(g("ABC")$req_per_1k_hh_yr - 5000) < 1e-9)
# XYZ: hh 500 -> reliable; rate = 1000*250/500/2 = 250
stopifnot(g("XYZ")$reliable_base, abs(g("XYZ")$req_per_1k_hh_yr - 250) < 1e-9)
# QRS: hh 0 -> no base, NA rate (no divide-by-zero)
stopifnot(isFALSE(g("QRS")$has_households), isFALSE(g("QRS")$reliable_base),
          is.na(g("QRS")$req_per_1k_hh_yr))
# ZZZ: unmatched -> NA households, NA rate
stopifnot(is.na(g("ZZZ")$households), isFALSE(g("ZZZ")$has_households),
          is.na(g("ZZZ")$req_per_1k_hh_yr))

# frame_years must scale the rate (half the years -> double the annualized rate)
dem1 <- build_community_demand(counts, cw, frame_years = 1)
stopifnot(abs(dem1[dem1$comm_code == "XYZ", ]$req_per_1k_hh_yr - 500) < 1e-9)

cat("ALL HOUSEHOLD TESTS PASSED\n")
