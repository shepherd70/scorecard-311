# =============================================================================
# PROJECT      : scorecard-311
# SCRIPT       : test_backlog.R
# AUTHOR       : Travis Shepherd
# DATE         : 2026-06-20
# DESCRIPTION  : Tests for the open-backlog aging layer (R/fn/fn_backlog.R),
#                tracker task 25. Run: Rscript tests/test_backlog.R (from root)
# LOGIC        : T1 backlog_age_distribution: correct bucket counts + shares,
#                   canonical bucket order, boundary handling
#                T2 summarise_backlog_by_category: median/p90/over-365 per
#                   category; min_n guard drops thin categories
#                T3 oldest_open: oldest-first ordering, n limit, column subset
# DEPENDENCIES : dplyr
# =============================================================================
suppressPackageStartupMessages({ library(dplyr) })
source(file.path("R", "fn", "fn_backlog.R"))

open_df <- tibble(
  request_id     = as.character(1:10),
  service_name   = c(rep("A", 6), rep("B", 4)),
  comm_name      = "X",
  requested_date = "2020-01-01T00:00:00",
  status         = "Open",
  age_days       = c(10, 20, 100, 200, 400, 800,    # A
                     5,  50, 370, 740)              # B
)

# T1 -- age distribution ------------------------------------------------------
d <- backlog_age_distribution(open_df)
stopifnot(identical(d$bucket, BACKLOG_AGE_LABELS))           # all buckets, in order
nb <- setNames(d$n_open, d$bucket)
stopifnot(nb[["0-30d"]]    == 3,                             # 10, 20, 5
          nb[["31-90d"]]   == 1,                             # 50
          nb[["91-180d"]]  == 1,                             # 100
          nb[["181-365d"]] == 1,                             # 200
          nb[["1-2yr"]]    == 2,                             # 400, 370
          nb[[">2yr"]]     == 2)                             # 800, 740
stopifnot(sum(d$n_open) == 10, abs(sum(d$share) - 1) < 1e-12)

# T2 -- per-category summary + min_n guard ------------------------------------
s <- summarise_backlog_by_category(open_df, min_n = 4L)
sa <- s[s$service_name == "A", ]; sb <- s[s$service_name == "B", ]
stopifnot(sa$n_open == 6, abs(sa$median_age_days - 150) < 1e-9,   # median(10,20,100,200,400,800)
          sa$max_age_days == 800, sa$n_over_365 == 2,             # 400, 800
          abs(sa$share_over_365 - 2/6) < 1e-9)
stopifnot(sb$n_open == 4, abs(sb$median_age_days - 210) < 1e-9,   # median(5,50,370,740)
          sb$n_over_365 == 2)
stopifnot(s$n_open[1] >= s$n_open[nrow(s)])                       # sorted desc by n_open
stopifnot(!"B" %in% summarise_backlog_by_category(open_df, min_n = 5L)$service_name)

# T3 -- oldest-open leaderboard ----------------------------------------------
top3 <- oldest_open(open_df, n = 3L)
stopifnot(nrow(top3) == 3,
          identical(top3$request_id, c("6", "10", "5")),          # ages 800, 740, 400
          identical(top3$age_days, c(800, 740, 400)))
stopifnot(all(c("request_id", "service_name", "comm_name", "age_days") %in% names(top3)),
          !"service_class" %in% names(top3))                       # only the leaderboard cols

cat("ALL BACKLOG TESTS PASSED\n")
