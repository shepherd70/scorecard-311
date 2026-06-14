# =============================================================================
# PROJECT      : scorecard-311
# SCRIPT       : 04_ingest_equity.R
# AUTHOR       : Travis Shepherd
# DATE         : 2026-06-14
# DESCRIPTION  : Ingests the Calgary Equity Index (tracker task 12) and builds a
#                community -> equity-score crosswalk for the responsiveness
#                overlay. Small reference pull (~113 CSA rows); safe to re-run.
# LOGIC        : 1. fetch_equity_index() -> overall weighted score per CSA
#                2. build_community_equity() -> explode to community grain,
#                   mean score for multi-CSA communities
#                3. persist equity_index (community grain) to SQLite + CSV
# DEPENDENCIES : see 00_setup.R
# =============================================================================

source(here::here("R", "00_setup.R"))

con <- db_connect()
on.exit(DBI::dbDisconnect(con), add = TRUE)

equity_raw <- fetch_equity_index()
community_equity <- build_community_equity(equity_raw)

DBI::dbWriteTable(con, "equity_index", community_equity, overwrite = TRUE)
if (requireNamespace("readr", quietly = TRUE)) {
  readr::write_csv(community_equity, here::here("output", "equity_index.csv"))
} else {
  utils::write.csv(community_equity, here::here("output", "equity_index.csv"),
                   row.names = FALSE)
}

multi <- sum(community_equity$n_csa > 1L)
message(sprintf(
  "Equity crosswalk built: %d communities (%d span >1 CSA, score averaged). Currency: %s.",
  nrow(community_equity), multi,
  paste(unique(community_equity$equity_currency), collapse = "/")))
message(sprintf("  score range %.1f -> %.1f (lower = more disadvantaged).",
                min(community_equity$equity_score), max(community_equity$equity_score)))
