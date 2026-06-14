# =============================================================================
# PROJECT      : scorecard-311
# SCRIPT       : test_equity.R
# AUTHOR       : Travis Shepherd
# DATE         : 2026-06-14
# DESCRIPTION  : Tests for the equity overlay (fn_equity.R, tracker tasks 12-13).
#                Run: Rscript tests/test_equity.R (from project root)
# LOGIC        : T1 build_community_equity: explode CSA->community, single-CSA
#                   community keeps its score, multi-CSA community is averaged
#                   with n_csa = 2, names upper/trimmed
#                T2 test_equity_association: structure + a constructed negative
#                   relationship (lower equity -> slower rank) yields rho < 0
# DEPENDENCIES : dplyr, tidyr (base stats)
# =============================================================================
suppressPackageStartupMessages({library(dplyr); library(tidyr)})
source(file.path("R", "fn", "fn_equity.R"))

# T1 -- crosswalk explode + averaging -----------------------------------------
raw <- data.frame(
  csa_label     = c("1.NW", "2.NW", "3.SE"),
  communities   = c("alpha, Beta ", "BETA", "Gamma"),
  value         = c(40, 60, 50),
  status        = c("a", "b", "c"),
  data_currency = c("2021", "2021", "2021"),
  stringsAsFactors = FALSE)
ce <- build_community_equity(raw)

get <- function(cn) ce[ce$comm_name == cn, ]
stopifnot(
  nrow(ce) == 3L,                                   # ALPHA, BETA, GAMMA
  all(ce$comm_name == toupper(trimws(ce$comm_name))),
  isTRUE(all.equal(get("ALPHA")$equity_score, 40)),  get("ALPHA")$n_csa == 1L,
  isTRUE(all.equal(get("BETA")$equity_score, 50)),   get("BETA")$n_csa == 2L,  # (40+60)/2
  isTRUE(all.equal(get("GAMMA")$equity_score, 50)),  get("GAMMA")$n_csa == 1L)

# T2 -- association: constructed lower-equity-is-slower -> negative rho --------
# Two categories, equity rising A<B<C<D<E; km_pctile falls as equity rises.
comm  <- c("A", "B", "C", "D", "E")
equity <- data.frame(comm_name = comm, equity_score = c(30, 45, 60, 75, 90),
                     n_csa = 1L, equity_currency = "2021", stringsAsFactors = FALSE)
mk <- function(svc, km) data.frame(
  comm_name = comm, service_name = svc, km_median_days = km,
  km_pctile = (rank(km) - 1) / (length(km) - 1), n = 50L, stringsAsFactors = FALSE)
sc <- rbind(mk("X", c(100, 80, 60, 40, 20)),
            mk("Y", c(90, 85, 70, 50, 30)))

res <- test_equity_association(sc, equity, min_cats_n = 5L)
stopifnot(
  all(c("joined", "pooled", "per_category", "coverage") %in% names(res)),
  res$coverage$cells_with_equity == 10L,
  res$pooled$spearman_rho < 0,                     # lower equity -> slower rank
  nrow(res$per_category) == 2L,
  all(res$per_category$rho < 0))

cat("ALL EQUITY-OVERLAY TESTS PASSED\n")
