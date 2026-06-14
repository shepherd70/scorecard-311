# =============================================================================
# PROJECT      : scorecard-311
# SCRIPT       : 05_equity_analysis.R
# AUTHOR       : Travis Shepherd
# DATE         : 2026-06-14
# DESCRIPTION  : Tests whether within-category 311 responsiveness is
#                systematically associated with community equity (tracker task
#                13) -- the project's headline question. Reads the scorecard
#                (03) and equity crosswalk (04) from SQLite.
# LOGIC        : join scored cells to community equity -> pooled Spearman + lm
#                of km_pctile (within-category rank, higher = slower) on equity
#                score, plus the distribution of per-category Spearman rhos.
#                Negative association = lower-equity communities rank slower.
# DEPENDENCIES : see 00_setup.R
# =============================================================================

source(here::here("R", "00_setup.R"))

con <- db_connect()
on.exit(DBI::dbDisconnect(con), add = TRUE)

scorecard <- DBI::dbGetQuery(con, "SELECT * FROM scorecard") |> dplyr::as_tibble()
community_equity <- DBI::dbGetQuery(con, "SELECT * FROM equity_index") |>
  dplyr::as_tibble()

res <- test_equity_association(scorecard, community_equity)

cov <- res$coverage
message(sprintf(
  "Coverage: %s of %s scored cells have equity (%s of %s scored communities).",
  format(cov$cells_with_equity, big.mark = ","),
  format(cov$scored_cells, big.mark = ","),
  cov$communities_equity, cov$communities_scored))

cat("\n=== Pooled association (km_pctile ~ equity_score) ===\n")
print(as.data.frame(res$pooled), row.names = FALSE)
cat("Interpretation: negative slope / rho => lower-equity communities rank",
    "slower within category.\n")

pc <- res$per_category
cat(sprintf("\n=== Per-category Spearman (equity vs KM median), %d categories ===\n",
            nrow(pc)))
cat(sprintf("  median rho: %.3f | %% negative (disadvantaged slower): %.0f%% | n: %d\n",
            stats::median(pc$rho), 100 * mean(pc$rho < 0), nrow(pc)))
cat("  most negative (strongest disadvantage->slow signal):\n")
print(as.data.frame(utils::head(pc, 6)), row.names = FALSE)
cat("  most positive:\n")
print(as.data.frame(utils::tail(pc, 6)), row.names = FALSE)

# Persist -----------------------------------------------------------------------
DBI::dbWriteTable(con, "equity_association", pc, overwrite = TRUE)
if (requireNamespace("readr", quietly = TRUE)) {
  readr::write_csv(pc, here::here("output", "equity_association_by_category.csv"))
  readr::write_csv(res$joined, here::here("output", "equity_scorecard_joined.csv"))
} else {
  utils::write.csv(pc, here::here("output", "equity_association_by_category.csv"),
                   row.names = FALSE)
  utils::write.csv(res$joined, here::here("output", "equity_scorecard_joined.csv"),
                   row.names = FALSE)
}
message("\nWrote equity_association (per-category) + joined cell-level table.")
