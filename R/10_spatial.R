# =============================================================================
# PROJECT      : scorecard-311
# SCRIPT       : 10_spatial.R
# AUTHOR       : Travis Shepherd
# DATE         : 2026-06-20
# DESCRIPTION  : Spatial hot-spot layer (tracker task 26). Tests whether slow
#                311 service clusters geographically -- are slow communities near
#                other slow communities? -- complementing the equity overlay
#                (which found no association with the equity index).
# LOGIC        : 1. Community centroids = mean of each community's request points
#                   (in the Calgary bbox; >= 30 located points).
#                2. Community slowness = mean within-category percentile rank
#                   (km_pctile from the scorecard) over its scored cells.
#                3. k-NN (k=6) spatial weights over centroids.
#                4. Global Moran's I (does the rank cluster?) + Getis-Ord Gi*
#                   per community (hot = slow cluster, cold = fast cluster).
#                5. Per-category Moran's I for categories with >= 30 communities.
#                All spatial stats are hand-rolled in base R (fn_spatial.R) -- no
#                sf / spdep, matching the project's minimal-deps house style.
# DEPENDENCIES : see 00_setup.R (must run 03_build_metrics.R first for scorecard)
# =============================================================================

source(here::here("R", "00_setup.R"))

SPATIAL_K         <- 6L     # nearest neighbours
SPATIAL_MIN_CELLS <- 5L     # min scored categories for a community's mean rank
SPATIAL_MIN_COMM  <- 30L    # min communities for a per-category Moran's I
HOT_Z             <- 1.96   # |Gi* z| for hot/cold classification

con <- db_connect()
on.exit(DBI::dbDisconnect(con), add = TRUE)

norm_key <- function(s) toupper(trimws(s))

# 1. Community centroids from request points ----------------------------------
points <- DBI::dbGetQuery(con,
  "SELECT comm_code, comm_name, longitude, latitude
     FROM requests WHERE longitude IS NOT NULL AND latitude IS NOT NULL") |>
  dplyr::as_tibble()
centroids <- community_centroids(points, min_points = 30L) |>
  dplyr::mutate(k = norm_key(comm_name))
message(sprintf("Centroids: %d communities with >= 30 located requests.",
                nrow(centroids)))

# 2. Community slowness = mean within-category rank ---------------------------
scorecard <- DBI::dbGetQuery(con,
  "SELECT comm_name, service_name, km_pctile FROM scorecard WHERE km_pctile IS NOT NULL") |>
  dplyr::as_tibble()
comm_rank <- scorecard |>
  dplyr::summarise(n_cells = dplyr::n(), mean_pctile = mean(km_pctile),
                   .by = comm_name) |>
  dplyr::transmute(k = norm_key(comm_name), n_cells, mean_pctile)

analysis <- centroids |>
  dplyr::inner_join(comm_rank, by = "k") |>
  dplyr::filter(n_cells >= SPATIAL_MIN_CELLS) |>
  dplyr::arrange(comm_code)
message(sprintf("Spatial analysis set: %d communities (>= %d scored categories each).",
                nrow(analysis), SPATIAL_MIN_CELLS))

# 3-4. Global Moran's I + Getis-Ord Gi* on the mean rank ----------------------
coords <- as.matrix(analysis[, c("lon", "lat")])
W  <- knn_weights(coords, k = SPATIAL_K, row_std = TRUE)
Wb <- knn_weights(coords, k = SPATIAL_K, row_std = FALSE, include_self = TRUE)

overall <- morans_i_test(analysis$mean_pctile, W)
analysis$gi_star_z <- getis_ord_gstar(analysis$mean_pctile, Wb)
analysis$hotspot <- dplyr::case_when(
  analysis$gi_star_z >=  HOT_Z ~ "hot (slow cluster)",
  analysis$gi_star_z <= -HOT_Z ~ "cold (fast cluster)",
  TRUE                         ~ "none"
)

spatial_communities <- analysis |>
  dplyr::select(comm_code, comm_name, lon, lat, n_points, n_cells,
                mean_pctile, gi_star_z, hotspot) |>
  dplyr::arrange(dplyr::desc(gi_star_z))

spatial_overall <- dplyr::tibble(
  n_comm = overall$n, k = SPATIAL_K, morans_i = overall$morans_i,
  expected = overall$expected, z = overall$z, p_value = overall$p_value)

# 5. Per-category Moran's I ----------------------------------------------------
sc_geo <- scorecard |>
  dplyr::mutate(k = norm_key(comm_name)) |>
  dplyr::inner_join(dplyr::select(centroids, k, lon, lat), by = "k")

spatial_autocorr <- sc_geo |>
  dplyr::group_by(service_name) |>
  dplyr::filter(dplyr::n() >= SPATIAL_MIN_COMM) |>
  dplyr::group_modify(function(.x, .key) {
    if (stats::var(.x$km_pctile) == 0) {
      return(dplyr::tibble(n_comm = nrow(.x), morans_i = NA_real_,
                           z = NA_real_, p_value = NA_real_))
    }
    Wc <- knn_weights(as.matrix(.x[, c("lon", "lat")]), k = SPATIAL_K, row_std = TRUE)
    t  <- morans_i_test(.x$km_pctile, Wc)
    dplyr::tibble(n_comm = nrow(.x), morans_i = t$morans_i, z = t$z, p_value = t$p_value)
  }) |>
  dplyr::ungroup() |>
  dplyr::filter(!is.na(morans_i)) |>
  dplyr::arrange(dplyr::desc(morans_i))

# Report -----------------------------------------------------------------------
message(sprintf(
  "\nGlobal Moran's I (mean within-category rank): I = %.3f (E = %.3f), z = %.2f, p = %.3g.",
  overall$morans_i, overall$expected, overall$z, overall$p_value))
message(sprintf("Interpretation: %s.",
  if (overall$p_value < 0.05 && overall$morans_i > overall$expected)
    "slow communities DO cluster geographically (positive, significant)"
  else if (overall$p_value < 0.05 && overall$morans_i < overall$expected)
    "slowness is spatially dispersed (negative, significant)"
  else "no significant global spatial clustering of slowness"))

hs <- table(factor(spatial_communities$hotspot,
                   levels = c("hot (slow cluster)", "none", "cold (fast cluster)")))
message(sprintf("Gi* hot-spots: %d hot (slow) / %d cold (fast) / %d none.",
                hs[["hot (slow cluster)"]], hs[["cold (fast cluster)"]], hs[["none"]]))

cat("\n=== Hottest (slowest-clustered) communities ===\n")
print(as.data.frame(utils::head(spatial_communities, 6)), row.names = FALSE)
cat("\n=== Coldest (fastest-clustered) communities ===\n")
print(as.data.frame(utils::tail(spatial_communities, 6)), row.names = FALSE)

sig <- sum(spatial_autocorr$p_value < 0.05 & spatial_autocorr$morans_i > 0, na.rm = TRUE)
cat(sprintf("\n=== Per-category Moran's I: %d categories tested, %d with significant positive clustering (p<0.05) ===\n",
            nrow(spatial_autocorr), sig))
print(as.data.frame(utils::head(spatial_autocorr, 6)), row.names = FALSE)

# Static hot-spot map (base graphics; output/ is gitignored) ------------------
tryCatch({
  grDevices::png(here::here("output", "spatial_hotspots.png"),
                 width = 950, height = 950, res = 120)
  cols <- dplyr::case_when(
    spatial_communities$hotspot == "hot (slow cluster)"  ~ "#d6391f",
    spatial_communities$hotspot == "cold (fast cluster)" ~ "#2b6cb0",
    TRUE                                                  ~ "#9aa6b8")
  plot(spatial_communities$lon, spatial_communities$lat, pch = 19, col = cols,
       cex = 0.7, asp = 1.4, xlab = "Longitude", ylab = "Latitude",
       main = "Calgary 311 responsiveness hot-spots (Getis-Ord Gi*)")
  graphics::legend("topright", bty = "n", pch = 19,
                   col = c("#d6391f", "#9aa6b8", "#2b6cb0"),
                   legend = c("hot (slow cluster)", "none", "cold (fast cluster)"))
  grDevices::dev.off()
  message("\nWrote output/spatial_hotspots.png")
}, error = function(e) message("Map skipped: ", conditionMessage(e)))

# Persist ----------------------------------------------------------------------
DBI::dbWriteTable(con, "spatial_communities", spatial_communities, overwrite = TRUE)
DBI::dbWriteTable(con, "spatial_autocorr",    spatial_autocorr,    overwrite = TRUE)
DBI::dbWriteTable(con, "spatial_overall",     spatial_overall,     overwrite = TRUE)
if (requireNamespace("readr", quietly = TRUE)) {
  readr::write_csv(spatial_communities, here::here("output", "spatial_communities.csv"))
  readr::write_csv(spatial_autocorr,    here::here("output", "spatial_autocorr_by_category.csv"))
  readr::write_csv(spatial_overall,     here::here("output", "spatial_overall.csv"))
} else {
  utils::write.csv(spatial_communities, here::here("output", "spatial_communities.csv"),        row.names = FALSE)
  utils::write.csv(spatial_autocorr,    here::here("output", "spatial_autocorr_by_category.csv"), row.names = FALSE)
  utils::write.csv(spatial_overall,     here::here("output", "spatial_overall.csv"),             row.names = FALSE)
}
message("\nWrote spatial_communities + spatial_autocorr + spatial_overall.")
