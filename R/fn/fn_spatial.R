# =============================================================================
# PROJECT      : scorecard-311
# SCRIPT       : fn_spatial.R
# AUTHOR       : Travis Shepherd
# DATE         : 2026-06-20
# DESCRIPTION  : Spatial hot-spot layer (tracker task 26). Tests whether slow
#                service CLUSTERS geographically -- are slow communities near
#                other slow communities? -- a different question from the equity
#                overlay (which found no association with the equity index).
# LOGIC        : Community centroids are the mean of that community's request
#                points. A k-nearest-neighbour graph over the centroids gives the
#                spatial weights. On those weights we compute Moran's I (global
#                clustering of the within-category slowness rank) and Getis-Ord
#                Gi* (per-community hot/cold-spot z-scores). All hand-rolled in
#                base R -- the standard formulas -- to keep the project free of
#                the heavy sf/spdep dependency trees, matching its minimal-deps,
#                base-graphics house style. Significance uses the normal-
#                approximation (randomisation) variance, i.e. the same analytic
#                test spdep::moran.test reports by default.
# CAVEAT       : Centroids from request points approximate community centres;
#                k-NN weights are a modelling choice (k is a parameter). The
#                input rank (km_pctile) is already within-category, so a positive
#                Moran's I means the slowness RANK clusters, independent of the
#                category mix.
# DEPENDENCIES : dplyr, stats (pnorm). No sf / spdep.
# NOTE         : Roxygen @export tags are forward-looking for the planned
#                yyc.open package; these functions are source()d, not installed.
# =============================================================================

# Generous Calgary bounding box -- drops null-island / out-of-region bad coords.
CALGARY_BBOX <- list(lon = c(-114.5, -113.7), lat = c(50.7, 51.3))

#' Great-circle distance in kilometres (haversine), vectorised
#'
#' @param lon1,lat1,lon2,lat2 Numeric (degrees); recycled.
#' @return Numeric vector of distances in km.
#' @export
haversine_km <- function(lon1, lat1, lon2, lat2) {
  R <- 6371; rad <- pi / 180
  dlat <- (lat2 - lat1) * rad; dlon <- (lon2 - lon1) * rad
  a <- sin(dlat / 2)^2 +
    cos(lat1 * rad) * cos(lat2 * rad) * sin(dlon / 2)^2
  2 * R * asin(pmin(1, sqrt(a)))
}

#' Community centroids from request points
#'
#' Mean longitude/latitude per community over points inside the Calgary bounding
#' box, with the located-point count. Communities with fewer than min_points
#' located requests are dropped (centroid too unstable).
#'
#' @param points_df Tibble/data.frame with comm_code, comm_name, longitude,
#'   latitude.
#' @param min_points Integer. Minimum located points for a centroid. Default 30.
#' @return Tibble: comm_code, comm_name, lon, lat, n_points.
#' @export
community_centroids <- function(points_df, min_points = 30L) {
  points_df |>
    dplyr::filter(
      !is.na(longitude), !is.na(latitude),
      longitude >= CALGARY_BBOX$lon[1], longitude <= CALGARY_BBOX$lon[2],
      latitude  >= CALGARY_BBOX$lat[1], latitude  <= CALGARY_BBOX$lat[2],
      !is.na(comm_code), nzchar(trimws(comm_code))
    ) |>
    dplyr::summarise(
      comm_name = dplyr::first(comm_name),
      lon       = mean(longitude),
      lat       = mean(latitude),
      n_points  = dplyr::n(),
      .by = comm_code
    ) |>
    dplyr::filter(n_points >= min_points)
}

#' k-nearest-neighbour spatial weights matrix
#'
#' Builds an n x n weight matrix from a coordinate matrix using great-circle
#' k-NN. Self is never a neighbour during selection; include_self adds a unit
#' self-weight afterwards (for Getis-Ord Gi*). Row standardisation (Moran's I)
#' divides each row by its neighbour count.
#'
#' @param coords Numeric matrix, columns (lon, lat).
#' @param k Integer. Neighbours per point. Default 6 (capped at n-1).
#' @param row_std Logical. Row-standardise. Default TRUE.
#' @param include_self Logical. Add a unit self-weight. Default FALSE.
#' @return Numeric n x n weight matrix.
#' @export
knn_weights <- function(coords, k = 6L, row_std = TRUE, include_self = FALSE) {
  n <- nrow(coords)
  k <- min(k, n - 1L)
  lon <- coords[, 1]; lat <- coords[, 2]
  W <- matrix(0, n, n)
  for (i in seq_len(n)) {
    d <- haversine_km(lon[i], lat[i], lon, lat)
    d[i] <- Inf
    nb <- order(d)[seq_len(k)]
    W[i, nb] <- 1
    if (include_self) W[i, i] <- 1
  }
  if (row_std) W <- W / pmax(rowSums(W), 1)
  W
}

#' Global Moran's I
#'
#' @param x Numeric vector of values, aligned to the rows of W.
#' @param W Numeric weight matrix.
#' @return Numeric scalar: Moran's I.
#' @export
morans_i <- function(x, W) {
  n  <- length(x)
  z  <- x - mean(x)
  S0 <- sum(W)
  (n / S0) * (sum(W * outer(z, z)) / sum(z^2))
}

#' Moran's I with a normal-approximation significance test
#'
#' Uses the randomisation-assumption variance (the analytic test
#' spdep::moran.test reports by default). E[I] = -1/(n-1); positive z => values
#' cluster, negative => dispersed/checkerboard.
#'
#' @param x Numeric vector aligned to W.
#' @param W Numeric weight matrix.
#' @return List: morans_i, expected, sd, z, p_value (two-sided), n.
#' @export
morans_i_test <- function(x, W) {
  n  <- length(x)
  I  <- morans_i(x, W)
  E  <- -1 / (n - 1)
  S0 <- sum(W)
  S1 <- 0.5 * sum((W + t(W))^2)
  S2 <- sum((rowSums(W) + colSums(W))^2)
  varI <- (n^2 * S1 - n * S2 + 3 * S0^2) / ((n^2 - 1) * S0^2) - E^2
  sdI  <- sqrt(varI)
  z    <- (I - E) / sdI
  list(morans_i = I, expected = E, sd = sdI, z = z,
       p_value = 2 * stats::pnorm(-abs(z)), n = n)
}

#' Getis-Ord Gi* hot-spot z-scores
#'
#' Standard Gi* (Ord & Getis 1995): a positive z marks a community embedded in a
#' cluster of HIGH values (e.g. slow service); negative marks a low cluster. The
#' weights should include the focal unit (include_self = TRUE).
#'
#' @param x Numeric vector aligned to Wb.
#' @param Wb Numeric weight matrix including self-weights.
#' @return Numeric vector of Gi* z-scores.
#' @export
getis_ord_gstar <- function(x, Wb) {
  n    <- length(x)
  xbar <- mean(x)
  S    <- sqrt(sum(x^2) / n - xbar^2)
  Wi   <- rowSums(Wb)
  num  <- as.vector(Wb %*% x) - xbar * Wi
  den  <- S * sqrt((n * rowSums(Wb^2) - Wi^2) / (n - 1))
  num / den
}
