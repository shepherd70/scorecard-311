# =============================================================================
# PROJECT      : scorecard-311
# SCRIPT       : test_seasonal.R
# AUTHOR       : Travis Shepherd
# DATE         : 2026-06-20
# DESCRIPTION  : Tests for the winter-only seasonal handling (config/seasonal.R),
#                tracker task 11. Run: Rscript tests/test_seasonal.R (from root)
# LOGIC        : T1 detect_winter_seasonal flags a winter-concentrated category
#                   and not a flat one; winter_share computed correctly
#                T2 the min_n guard: a 100%-winter but tiny category is NOT
#                   flagged (too little base to trust)
#                T3 restrict_to_winter drops off-season rows for seasonal
#                   categories only, leaves others intact, and tags season_scope
#                T4 the requested_dt (POSIXct) input path works, not just the
#                   raw requested_date string path
# DEPENDENCIES : dplyr, lubridate
# =============================================================================
suppressPackageStartupMessages({library(dplyr); library(lubridate)})
source(file.path("config", "seasonal.R"))

iso <- function(months) sprintf("2025-%02d-15T12:00:00", months)

# Synthetic frame: one sharply-winter category, one flat, one tiny-winter ------
df <- bind_rows(
  tibble(service_name = "WinterCat",                       # 576 winter / 24 Jul
         requested_date = iso(c(rep(c(1L, 2L, 12L), each = 192L), rep(7L, 24L)))),
  tibble(service_name = "FlatCat",                         # 50 per month, flat
         requested_date = iso(rep(1:12, each = 50L))),
  tibble(service_name = "TinyWinter",                      # all January, n < min
         requested_date = iso(rep(1L, 40L)))
)

# T1 -- detection flags only the winter-concentrated, well-populated category --
seas <- detect_winter_seasonal(df)
flagged <- seas$service_name[seas$is_winter_seasonal]
stopifnot(identical(flagged, "WinterCat"))
ws <- setNames(seas$winter_share, seas$service_name)
stopifnot(abs(ws[["WinterCat"]] - 0.96) < 1e-9,            # 576 / 600
          abs(ws[["FlatCat"]]   - 250 / 600) < 1e-9)       # Nov-Mar = 5/12

# T2 -- min_n guard: 100% winter but only 40 rows must NOT be flagged ----------
stopifnot(abs(ws[["TinyWinter"]] - 1) < 1e-9,
          isFALSE(seas$is_winter_seasonal[seas$service_name == "TinyWinter"]))

# T3 -- restriction drops off-season seasonal rows only, tags season_scope -----
res <- restrict_to_winter(df, flagged)
stopifnot(!".mon" %in% names(res),
          "season_scope" %in% names(res))
n_by <- table(res$service_name)
stopifnot(n_by[["WinterCat"]]  == 576,                     # 24 July rows dropped
          n_by[["FlatCat"]]    == 600,                     # untouched
          n_by[["TinyWinter"]] == 40)                      # untouched
scope <- res |> distinct(service_name, season_scope) |>
  with(setNames(season_scope, service_name))
stopifnot(scope[["WinterCat"]]  == "winter-only",
          scope[["FlatCat"]]    == "all-year",
          scope[["TinyWinter"]] == "all-year")
# every retained WinterCat row is genuinely in a winter month
wc_months <- month(as_datetime(res$requested_date[res$service_name == "WinterCat"]))
stopifnot(all(wc_months %in% WINTER_MONTHS))

# T4 -- the POSIXct requested_dt input path works too --------------------------
df2 <- df |> mutate(requested_dt = as_datetime(requested_date)) |>
  select(-requested_date)
seas2 <- detect_winter_seasonal(df2)
stopifnot(identical(seas2$service_name[seas2$is_winter_seasonal], "WinterCat"))
res2 <- restrict_to_winter(df2, "WinterCat")
stopifnot(sum(res2$service_name == "WinterCat") == 576)

cat("ALL SEASONAL TESTS PASSED\n")
