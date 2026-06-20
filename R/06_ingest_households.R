# =============================================================================
# PROJECT      : scorecard-311
# SCRIPT       : 06_ingest_households.R
# AUTHOR       : Travis Shepherd
# DATE         : 2026-06-20
# DESCRIPTION  : Per-household normalization layer (tracker task 10). Ingests
#                community household counts (2021 federal census, msjx-5ygv) and
#                turns 311 responsiveness request volume into a demand/intensity
#                context metric -- annualized requests per 1,000 households -- so
#                request volumes are comparable across communities of very
#                different size. Context only; the resolution-time scorecard is
#                untouched. Small reference pull (~313 rows); safe to re-run.
# LOGIC        : 1. fetch_households() + build_household_crosswalk()
#                2. count responsiveness requests per community over the SAME
#                   analysis frame as 03 (classify_service + exclusion policy)
#                3. build_community_demand() -> annualized requests / 1k households
#                4. persist community_households (SQLite + CSV) and report coverage
# DEPENDENCIES : see 00_setup.R (must run 02_ingest_requests.R first)
# =============================================================================

source(here::here("R", "00_setup.R"))

ANALYSIS_FROM <- lubridate::floor_date(Sys.Date(), "year") - lubridate::years(3)

con <- db_connect()
on.exit(DBI::dbDisconnect(con), add = TRUE)

# 1. Household crosswalk -------------------------------------------------------
crosswalk <- build_household_crosswalk(fetch_households())

# 2. Responsiveness request counts per community (same frame/scope as 03) ------
# Pull only the columns needed to classify and group; classify in R (the
# exclusion policy is name-based, not expressible in SQL) and drop the same
# non-responsiveness classes 03 excludes, so demand counts the reported problems
# the scorecard actually scores.
req <- DBI::dbGetQuery(con,
  "SELECT comm_code, comm_name, requested_date, service_name FROM requests
   WHERE requested_date >= ? AND status NOT IN ('TO BE DELETED')",
  params = list(format(ANALYSIS_FROM, "%Y-%m-%dT00:00:00"))) |>
  dplyr::as_tibble()

frame_years <- as.numeric(
  max(lubridate::as_datetime(req$requested_date)) -
  min(lubridate::as_datetime(req$requested_date))) / 365.25

request_counts <- req |>
  dplyr::mutate(service_class = classify_service(service_name)) |>
  dplyr::filter(!service_class %in% RESPONSIVENESS_EXCLUDED_CLASSES,
                !is.na(comm_code), nzchar(trimws(comm_code))) |>
  dplyr::summarise(n_requests = dplyr::n(),
                   comm_name  = dplyr::first(comm_name),
                   .by = comm_code)

# 3. Normalize -----------------------------------------------------------------
community_households <- build_community_demand(request_counts, crosswalk,
                                               frame_years = frame_years) |>
  dplyr::relocate(comm_code, comm_name, households, avg_hh_size,
                  n_requests, req_per_1k_hh_yr, reliable_base)

# 4. Persist -------------------------------------------------------------------
DBI::dbWriteTable(con, "community_households", community_households,
                  overwrite = TRUE)
if (requireNamespace("readr", quietly = TRUE)) {
  readr::write_csv(community_households,
                   here::here("output", "community_households.csv"))
} else {
  utils::write.csv(community_households,
                   here::here("output", "community_households.csv"),
                   row.names = FALSE)
}

# Coverage report --------------------------------------------------------------
matched   <- sum(community_households$has_households)
reliable  <- sum(community_households$reliable_base)
total_req <- sum(community_households$n_requests)
cov_req   <- sum(community_households$n_requests[community_households$has_households])
message(sprintf(
  "Household crosswalk: %d communities, %s total households (currency %s).",
  nrow(crosswalk), format(sum(crosswalk$households, na.rm = TRUE), big.mark = ","),
  paste(unique(crosswalk$households_currency), collapse = "/")))
message(sprintf(
  "Demand layer: %d of %d request-communities have a household base (%.1f%% of requests); frame %.2f yr.",
  matched, nrow(community_households), 100 * cov_req / total_req, frame_years))
message(sprintf(
  "  of those, %d have a reliable base (>= %d households); the rest are flagged low-confidence (stale 2021 denominator).",
  reliable, MIN_HOUSEHOLDS_RELIABLE))
rated <- community_households[community_households$reliable_base, ]
rated <- rated[order(-rated$req_per_1k_hh_yr), ]
message("Highest demand among reliable-base communities (annualized requests / 1,000 households):")
print(utils::head(as.data.frame(
  rated[, c("comm_name", "n_requests", "households", "req_per_1k_hh_yr")]), 8),
  row.names = FALSE)
