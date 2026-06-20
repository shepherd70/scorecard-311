# =============================================================================
# PROJECT      : scorecard-311
# SCRIPT       : test_spatial.R
# AUTHOR       : Travis Shepherd
# DATE         : 2026-06-20
# DESCRIPTION  : Tests for the spatial hot-spot layer (R/fn/fn_spatial.R),
#                tracker task 26. Run: Rscript tests/test_spatial.R (from root)
# LOGIC        : T1 haversine_km: zero, symmetry, ~111 km per equatorial degree
#                T2 knn_weights: correct nearest neighbours, row-standardisation,
#                   self handling
#                T3 morans_i: exact value (0.4) on a hand-computed 4-node chain;
#                   morans_i_test reports matching I and a finite z/p
#                T4 getis_ord_gstar: the centre of a high-value cluster has the
#                   largest (positive) Gi* z; community_centroids drops bad coords
# DEPENDENCIES : dplyr, stats
# =============================================================================
suppressPackageStartupMessages({ library(dplyr) })
source(file.path("R", "fn", "fn_spatial.R"))

# T1 -- haversine -------------------------------------------------------------
stopifnot(haversine_km(0, 0, 0, 0) == 0)
stopifnot(abs(haversine_km(0, 0, 1, 0) - 111.19) < 0.1)         # ~111 km / degree
stopifnot(abs(haversine_km(-114, 51, -113, 51) -
              haversine_km(-113, 51, -114, 51)) < 1e-9)         # symmetric

# T2 -- knn_weights -----------------------------------------------------------
coords <- cbind(lon = c(0, 1, 3, 6), lat = c(0, 0, 0, 0))       # unequal spacing
W1 <- knn_weights(coords, k = 1L, row_std = TRUE)
stopifnot(W1[1, 2] == 1, W1[2, 1] == 1, W1[3, 2] == 1, W1[4, 3] == 1)
stopifnot(all(abs(rowSums(W1) - 1) < 1e-12), all(diag(W1) == 0))
Wself <- knn_weights(coords, k = 1L, row_std = FALSE, include_self = TRUE)
stopifnot(all(diag(Wself) == 1), Wself[1, 2] == 1)

# T3 -- Moran's I exact on a hand-computed chain ------------------------------
# Chain 1-2-3-4, row-standardised; x = 1:4 (ordered => clustered). By hand I=0.4.
Wchain <- rbind(c(0, 1, 0, 0),
                c(.5, 0, .5, 0),
                c(0, .5, 0, .5),
                c(0, 0, 1, 0))
stopifnot(abs(morans_i(c(1, 2, 3, 4), Wchain) - 0.4) < 1e-12)
# a perfectly dispersed (checkerboard) pattern is negative
stopifnot(morans_i(c(1, 4, 1, 4), Wchain) < 0)
mt <- morans_i_test(c(1, 2, 3, 4), Wchain)
stopifnot(abs(mt$morans_i - 0.4) < 1e-12, abs(mt$expected + 1 / 3) < 1e-12,
          is.finite(mt$z), mt$p_value >= 0, mt$p_value <= 1)

# T4 -- Getis-Ord Gi*: centre of the high cluster has the largest z -----------
# 6 points in a line; the high values sit at indices 4-5-6.
coords6 <- cbind(lon = 0:5, lat = rep(0, 6))
Wb <- knn_weights(coords6, k = 2L, row_std = FALSE, include_self = TRUE)
gi <- getis_ord_gstar(c(1, 1, 1, 9, 9, 9), Wb)
stopifnot(which.max(gi) %in% c(4, 5),    # interior of the hot cluster
          gi[5] > 0, gi[2] < 0)          # hot vs cold sign

# community_centroids drops out-of-bbox / unlocated points --------------------
pts <- tibble(
  comm_code = c(rep("A", 3), rep("B", 2), "C"),
  comm_name = c(rep("AA", 3), rep("BB", 2), "CC"),
  longitude = c(-114.0, -114.1, -113.9,  0,  0, -114.0),  # B is null-island
  latitude  = c( 51.0,   51.05,  51.0,   0,  0,  51.0)
)
cen <- community_centroids(pts, min_points = 2L)
stopifnot("A" %in% cen$comm_code,        # 3 valid points
          !"B" %in% cen$comm_code,       # out of bbox -> 0 points
          !"C" %in% cen$comm_code)       # only 1 valid point < min_points
stopifnot(abs(cen$lon[cen$comm_code == "A"] - mean(c(-114.0, -114.1, -113.9))) < 1e-9)

cat("ALL SPATIAL TESTS PASSED\n")
