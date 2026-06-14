# =============================================================================
# PROJECT      : scorecard-311
# SCRIPT       : fn_equity.R
# AUTHOR       : Travis Shepherd
# DATE         : 2026-06-14
# DESCRIPTION  : Equity-overlay helpers (tracker tasks 12-13). Fetches the
#                Calgary Equity Index (CSA grain), builds a community -> equity
#                score crosswalk, and tests whether within-category 311
#                responsiveness is systematically associated with community
#                equity ("is the gap systematic?").
# LOGIC        : The index is published per CSA (Community Services Area); each
#                CSA's `communities` field lists 1+ communities. We explode that
#                to community grain and, for communities spanning >1 CSA, take
#                the MEAN overall score (n_csa records how many). The scorecard
#                is already within-category normalised (km_pctile = rank of KM
#                median within service_name), so the association test is a
#                clean read on whether lower-equity communities rank slower.
# CAVEAT       : Equity currency 2021; communities built/renamed since (e.g.
#                new-growth areas) have no score and drop out of the test. Mean-
#                over-CSA loses resolution for the multi-CSA communities. Both
#                are reported, not hidden.
# DEPENDENCIES : dplyr, tidyr, stats (cor.test, lm); RSocrata via fetch path.
# NOTE         : Roxygen @export tags are forward-looking for the planned
#                yyc.open package; these functions are source()d, not installed.
# =============================================================================

#' Fetch the Calgary Equity Index overall score per CSA
#'
#' Pulls the TOTAL WEIGHTED SCORE rows (one per CSA) from the Equity Index
#' Matrix. Higher score = better off; lower = more disadvantaged.
#'
#' @param dataset_id Character. Socrata dataset ID. Defaults to DATASET_EQUITY.
#' @param app_token Character or NULL. Socrata app token.
#' @return data.frame with csa_label, communities, value (score), status,
#'   data_currency.
#' @export
fetch_equity_index <- function(dataset_id = DATASET_EQUITY,
                               app_token  = APP_TOKEN) {
  url <- build_soql_url(
    dataset_id,
    select = "csa_label, communities, value, status, data_currency",
    where  = "indicator='TOTAL WEIGHTED SCORE'"
  )
  message("Fetching Calgary Equity Index ...")
  out <- RSocrata::read.socrata(url, app_token = app_token)
  message(sprintf("  ... %d CSA equity records", nrow(out)))
  out
}

#' Build a community -> equity-score crosswalk
#'
#' Explodes the per-CSA `communities` list to one row per community and, for
#' communities spanning multiple CSAs, averages the overall score.
#'
#' @param equity_raw data.frame from fetch_equity_index().
#' @return Tibble: comm_name (UPPER, trimmed), equity_score (mean over CSAs),
#'   n_csa (how many CSAs the community spans), equity_currency.
#' @export
build_community_equity <- function(equity_raw) {
  equity_raw |>
    dplyr::mutate(value = as.numeric(value)) |>
    tidyr::separate_rows(communities, sep = ",") |>
    dplyr::mutate(comm_name = toupper(trimws(communities))) |>
    dplyr::filter(nzchar(comm_name)) |>
    dplyr::summarise(
      equity_score    = mean(value, na.rm = TRUE),
      n_csa           = dplyr::n_distinct(csa_label),
      equity_currency = dplyr::first(data_currency),
      .by = comm_name
    ) |>
    dplyr::arrange(equity_score)
}

#' Test association between community equity and within-category responsiveness
#'
#' Joins the scored scorecard cells to community equity and tests whether the
#' within-category KM-median percentile rank (km_pctile; higher = slower) falls
#' as equity rises. Reports a pooled Spearman correlation, a pooled linear
#' slope, and the distribution of per-category Spearman correlations (the
#' direct "within-category, systematically?" read).
#'
#' @param scorecard Tibble from build_scorecard()|>rank_within_service(); needs
#'   comm_name, service_name, km_pctile, km_median_days, n.
#' @param community_equity Tibble from build_community_equity().
#' @param min_cats_n Integer. Minimum scored communities in a category for its
#'   per-category correlation to be computed. Default 8.
#' @return List: joined (tibble used for the test), pooled (one-row summary),
#'   per_category (tibble of per-service_name Spearman rho), coverage (list).
#' @export
test_equity_association <- function(scorecard, community_equity, min_cats_n = 8L) {
  scored <- scorecard |>
    dplyr::filter(!is.na(km_median_days), !is.na(km_pctile)) |>
    dplyr::mutate(comm_name = toupper(trimws(comm_name)))

  joined <- scored |>
    dplyr::inner_join(community_equity, by = "comm_name")

  coverage <- list(
    scored_cells       = nrow(scored),
    cells_with_equity  = nrow(joined),
    communities_scored = dplyr::n_distinct(scored$comm_name),
    communities_equity = dplyr::n_distinct(joined$comm_name)
  )

  # Pooled: km_pctile is already within-category, so a single correlation /
  # slope across all cells reads the systematic association directly.
  sp <- suppressWarnings(
    stats::cor.test(joined$equity_score, joined$km_pctile, method = "spearman"))
  fit <- stats::lm(km_pctile ~ equity_score, data = joined)
  cf  <- summary(fit)$coefficients
  pooled <- dplyr::tibble(
    n_cells       = nrow(joined),
    spearman_rho  = unname(sp$estimate),
    spearman_p    = sp$p.value,
    lm_slope      = cf["equity_score", "Estimate"],
    lm_slope_p    = cf["equity_score", "Pr(>|t|)"]
  )

  # Per-category: Spearman of equity vs KM median days within each service_name.
  per_category <- joined |>
    dplyr::group_by(service_name) |>
    dplyr::filter(dplyr::n() >= min_cats_n) |>
    dplyr::summarise(
      n_comm = dplyr::n(),
      rho    = suppressWarnings(
        stats::cor(equity_score, km_median_days, method = "spearman")),
      .groups = "drop"
    ) |>
    dplyr::filter(!is.na(rho)) |>
    dplyr::arrange(rho)

  list(joined = joined, pooled = pooled,
       per_category = per_category, coverage = coverage)
}
