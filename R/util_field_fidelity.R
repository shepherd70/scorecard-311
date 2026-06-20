# =============================================================================
# PROJECT      : scorecard-311
# SCRIPT       : util_field_fidelity.R
# AUTHOR       : Travis Shepherd
# DATE         : 2026-06-18
# DESCRIPTION  : Tracker task 5 -- spot-check ingested SQLite records against
#                the live Socrata portal for field-level fidelity. Draws a
#                seeded random sample of stored requests, re-fetches the same
#                service_request_id values from the portal, runs them through
#                the SAME map_columns() ingest transform, and compares every
#                mapped field. Writes a dated audit report to docs/.
# LOGIC        : Immutable fields (requested_date, service_name, comm_code/name,
#                source, longitude, latitude) MUST match exactly -- any
#                difference there is genuine ingest infidelity. Mutable fields
#                (status, closed_date, updated_date) may legitimately differ:
#                the store was captured 2026-06-14 and a request open then can
#                have closed since, so a mutable-field difference is classified
#                as expected DRIFT only when the portal shows a more-advanced
#                state (newer updated_date, or open->closed). Anything else is
#                a real MISMATCH.
# DEPENDENCIES : see 00_setup.R (RSocrata + live portal access required)
# RUN          : Rscript R/util_field_fidelity.R   (from project root)
# =============================================================================

source(here::here("R", "00_setup.R"))

SAMPLE_N <- 20L
SEED     <- 311L
COORD_TOL <- 1e-6
REPORT   <- here::here("docs", sprintf("field-fidelity-spotcheck-%s.md",
                                       format(Sys.Date(), "%Y-%m-%d")))

con <- db_connect()
on.exit(DBI::dbDisconnect(con), add = TRUE)

# --- 1. Seeded sample of stored records --------------------------------------
# Sample rowids (no deletes occur, so rowids are dense) for a cheap, seedable
# draw across the full 5.3M-row store without loading every id into memory.
set.seed(SEED)
max_rowid <- DBI::dbGetQuery(con, "SELECT MAX(rowid) AS m FROM requests")$m
cand      <- sample(seq_len(max_rowid), size = SAMPLE_N * 3L)   # oversample for safety
got <- DBI::dbGetQuery(con, sprintf(
  "SELECT * FROM requests WHERE rowid IN (%s)", paste(cand, collapse = ",")))
stopifnot(nrow(got) >= SAMPLE_N)
db_rows <- got[sort(sample(nrow(got), SAMPLE_N)), ]   # unbiased 20 of the draw
ids <- db_rows$request_id
message(sprintf("Sampled %d stored requests (seed %d).", length(ids), SEED))

# --- 2. Re-fetch the same records from the live portal -----------------------
idlist <- paste(sprintf("'%s'", ids), collapse = ", ")
where  <- sprintf("%s in (%s)", COLUMN_MAP[["request_id"]], idlist)
url    <- build_soql_url(DATASET_311, where = where)
message("Querying live portal for the sampled ids ...")
portal_raw <- RSocrata::read.socrata(url, app_token = APP_TOKEN)
message(sprintf("Portal returned %d of %d sampled ids.",
                length(unique(portal_raw[[COLUMN_MAP[["request_id"]]]])), length(ids)))

# Run the live rows through the EXACT ingest transform, then align to the
# stored rows by request_id. Identical transform => any field difference is
# data drift on the portal, not a format artifact.
portal_map <- map_columns(portal_raw)
pm <- portal_map[match(db_rows$request_id, portal_map$request_id), ]
found <- !is.na(pm$request_id)

# --- 3. Field-by-field comparison --------------------------------------------
fields      <- names(COLUMN_MAP)
num_fields  <- c("longitude", "latitude")
mutable     <- c("status", "closed_date", "updated_date")
immutable   <- setdiff(fields, c("request_id", mutable))

# Normalised equality: blank/NA collapse to NA; coords compared within tol.
val_eq <- function(a, b, numeric = FALSE) {
  if (numeric) {
    an <- suppressWarnings(as.numeric(a)); bn <- suppressWarnings(as.numeric(b))
    return((is.na(an) & is.na(bn)) |
           (!is.na(an) & !is.na(bn) & abs(an - bn) < COORD_TOL))
  }
  na_a <- is.na(a) | !nzchar(trimws(as.character(a)))
  na_b <- is.na(b) | !nzchar(trimws(as.character(b)))
  (na_a & na_b) |
    (!na_a & !na_b & trimws(as.character(a)) == trimws(as.character(b)))
}

# Build a long table of every (id x field) comparison.
rows <- list()
for (i in seq_along(ids)) {
  if (!found[i]) next
  for (f in fields) {
    if (f == "request_id") next
    dbv <- db_rows[[f]][i]; pv <- pm[[f]][i]
    eq  <- val_eq(dbv, pv, numeric = f %in% num_fields)
    rows[[length(rows) + 1L]] <- data.frame(
      request_id = ids[i], field = f, db = as.character(dbv),
      portal = as.character(pv), match = eq, mutable = f %in% mutable,
      stringsAsFactors = FALSE)
  }
}
cmp <- do.call(rbind, rows)

# Classify the non-matches.
cmp$class <- "MATCH"
cmp$class[!cmp$match & !cmp$mutable] <- "MISMATCH"        # immutable diff = real
# Mutable diff is expected DRIFT when the portal is the more-advanced state:
#   status open->closed, or a newer (later) updated_date/closed_date.
adv_status <- with(cmp, field == "status" & !match &
  (db %in% setdiff(c("Open", "Duplicate (Open)", NA), CLOSED_STATUSES)) &
  (portal %in% CLOSED_STATUSES))
adv_date <- with(cmp, field %in% c("updated_date", "closed_date") & !match &
  ((is.na(db) | !nzchar(db)) & !is.na(portal) & nzchar(portal) |   # NA -> set
   (!is.na(db) & !is.na(portal) & portal >= db)))                  # later stamp
cmp$class[!cmp$match & cmp$mutable & (adv_status | adv_date)] <- "DRIFT"
cmp$class[!cmp$match & cmp$mutable & cmp$class == "MATCH"]    <- "MISMATCH"

# --- 4. Verdict + report ------------------------------------------------------
not_found    <- ids[!found]
n_mismatch   <- sum(cmp$class == "MISMATCH")
n_drift      <- sum(cmp$class == "DRIFT")
immut_bad    <- subset(cmp, class == "MISMATCH" & !mutable)
verdict <- if (nrow(immut_bad) == 0L && length(not_found) == 0L && n_mismatch == 0L) {
  "PASS"
} else if (nrow(immut_bad) == 0L && n_mismatch == 0L) {
  "PASS (with portal-side notes)"
} else {
  "FAIL"
}

fmt_tbl <- function(df) {
  if (nrow(df) == 0L) return("_(none)_")
  paste(c(
    "| request_id | field | db | portal |",
    "|---|---|---|---|",
    apply(df, 1L, function(r) sprintf("| %s | %s | %s | %s |",
      r[["request_id"]], r[["field"]],
      ifelse(is.na(r[["db"]]) || !nzchar(r[["db"]]), "_NA_", r[["db"]]),
      ifelse(is.na(r[["portal"]]) || !nzchar(r[["portal"]]), "_NA_", r[["portal"]])))
  ), collapse = "\n")
}

drift_tbl <- subset(cmp, class == "DRIFT",
                    select = c(request_id, field, db, portal))
mism_tbl  <- subset(cmp, class == "MISMATCH",
                    select = c(request_id, field, db, portal))

lines <- c(
  sprintf("# 311 ingest field-fidelity spot-check (%s)", format(Sys.Date(), "%Y-%m-%d")),
  "",
  sprintf("**Tracker task 5.** Verdict: **%s**", verdict),
  "",
  sprintf("- Sample: %d stored requests, seeded (`set.seed(%d)`) random draw over the full store.",
          length(ids), SEED),
  sprintf("- Portal: dataset `%s` on `%s`, re-queried by `service_request_id`.",
          DATASET_311, SOCRATA_DOMAIN),
  sprintf("- Store captured 2026-06-14; checked %s, so legitimate drift is bounded to mutable fields.",
          format(Sys.Date(), "%Y-%m-%d")),
  sprintf("- Comparisons: %d (id x field). Immutable mismatches: **%d**. Genuine mutable mismatches: **%d**. Expected drift: %d.",
          nrow(cmp), nrow(immut_bad), n_mismatch - nrow(immut_bad), n_drift),
  sprintf("- Portal returned %d of %d sampled ids%s.",
          sum(found), length(ids),
          if (length(not_found)) paste0("; missing: ", paste(not_found, collapse = ", ")) else ""),
  "",
  "## Method",
  "",
  "Each sampled record's live portal row is run through the **same** `map_columns()`",
  "transform used at ingest, then compared field-by-field to the stored row. Immutable",
  "fields (`requested_date`, `service_name`, `comm_code`/`comm_name`, `source`,",
  "`longitude`, `latitude`) must match exactly. Mutable fields (`status`, `closed_date`,",
  "`updated_date`) are allowed to differ only as **DRIFT** (portal in a more-advanced",
  "state: open->closed or a later timestamp); anything else is a **MISMATCH**.",
  "",
  "## Sampled request ids",
  "",
  paste0("`", paste(ids, collapse = "`, `"), "`"),
  "",
  "## Expected drift (mutable fields, portal more advanced)",
  "",
  fmt_tbl(drift_tbl),
  "",
  "## Genuine mismatches",
  "",
  fmt_tbl(mism_tbl),
  ""
)
writeLines(lines, REPORT)

# --- 5. Console summary -------------------------------------------------------
cat(strrep("=", 70), "\n")
cat(sprintf("FIELD-FIDELITY SPOT-CHECK: %s\n", verdict))
cat(sprintf("  sampled ......... %d\n", length(ids)))
cat(sprintf("  portal found .... %d\n", sum(found)))
cat(sprintf("  comparisons ..... %d\n", nrow(cmp)))
cat(sprintf("  immutable bad ... %d\n", nrow(immut_bad)))
cat(sprintf("  mutable mismatch  %d\n", n_mismatch - nrow(immut_bad)))
cat(sprintf("  expected drift .. %d\n", n_drift))
if (nrow(immut_bad) > 0L) {
  cat("\n  IMMUTABLE MISMATCHES:\n")
  print(immut_bad[, c("request_id", "field", "db", "portal")], row.names = FALSE)
}
if (n_drift > 0L) {
  cat("\n  drift detail:\n")
  print(drift_tbl, row.names = FALSE)
}
cat(sprintf("\nReport written: %s\n", REPORT))
cat(strrep("=", 70), "\n")
