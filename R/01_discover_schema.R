# =============================================================================
# PROJECT      : 311-scorecard
# SCRIPT       : 01_discover_schema.R
# AUTHOR       : Travis Shepherd
# DATE         : 2026-06-12
# DESCRIPTION  : RUN THIS FIRST. Pulls a 25-row sample from the live dataset,
#                prints actual column names/types, checks them against
#                config/column_map.R, and snapshots the result to
#                docs/schema_snapshot.txt. The portal page is JS-rendered so
#                the schema could not be confirmed at scaffold time -- the
#                COLUMN_MAP values are expected names that MUST be verified
#                here before running the full ingest.
# LOGIC        : 1. Fetch 25 most recent rows via SoQL
#                2. Print str() of the sample
#                3. Diff live columns vs COLUMN_MAP; report matches/misses
#                4. Tabulate observed status_description values vs
#                   CLOSED_STATUSES
#                5. Write snapshot to docs/ for the repo record
# DEPENDENCIES : see 00_setup.R
# =============================================================================

source(here::here("R", "00_setup.R"))

# NOTE: Socrata JSON omits fields that are null in every sampled row, so a
# sample of non-geolocated requests (location_type = "None") would falsely
# report comm_code/comm_name/longitude/latitude as missing. Restrict the
# sample to geolocated rows so all mappable fields appear.
url <- build_soql_url(
  DATASET_311,
  where = sprintf("%s > '2026-01-01T00:00:00' AND comm_code IS NOT NULL",
                  COLUMN_MAP[["requested_date"]]),
  limit = 25
)
message("Sampling: ", url)
sample_df <- RSocrata::read.socrata(url, app_token = APP_TOKEN)

cat("\n========== LIVE SAMPLE STRUCTURE ==========\n")
str(sample_df, max.level = 1)

cat("\n========== COLUMN MAP CHECK ==========\n")
live_cols <- names(sample_df)
check <- dplyr::tibble(
  internal = names(COLUMN_MAP),
  expected = unname(COLUMN_MAP),
  found    = unname(COLUMN_MAP) %in% live_cols
)
print(check, n = Inf)

unmapped <- setdiff(live_cols, unname(COLUMN_MAP))
if (length(unmapped) > 0L) {
  cat("\nLive columns NOT in map (decide whether to add):\n")
  print(unmapped)
}

if (!all(check$found)) {
  cat("\n*** ACTION REQUIRED: fix config/column_map.R for the rows above",
      "marked FALSE, then re-run this script. ***\n")
} else {
  cat("\nAll mapped columns confirmed live. Safe to run 02_ingest_requests.R\n")
}

status_field <- COLUMN_MAP[["status"]]
if (status_field %in% live_cols) {
  cat("\n========== OBSERVED STATUS VALUES (sample) ==========\n")
  print(table(sample_df[[status_field]], useNA = "ifany"))
  cat("CLOSED_STATUSES currently set to:",
      paste(CLOSED_STATUSES, collapse = ", "), "\n")
  cat("Confirm these cover all terminal states before trusting metrics.\n")
}

# Snapshot for the repo record ------------------------------------------------
snap_path <- here::here("docs", "schema_snapshot.txt")
sink(snap_path)
cat("311-scorecard schema snapshot --", format(Sys.time()), "\n\n")
str(sample_df, max.level = 1)
cat("\nColumn map check:\n")
print(check, n = Inf)
sink()
message("\nSnapshot written: ", snap_path)
