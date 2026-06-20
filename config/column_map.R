# =============================================================================
# PROJECT      : scorecard-311
# SCRIPT       : column_map.R
# AUTHOR       : Travis Shepherd
# DATE         : 2026-06-12
# DESCRIPTION  : Single source of truth mapping Socrata API field names to
#                internal analysis names. ALL downstream code references this
#                map -- never raw Socrata names. If the portal renames a field,
#                fix it here and nowhere else.
# LOGIC        : Named character vector: names = internal, values = Socrata.
#                Run R/01_discover_schema.R after first pull to verify these
#                against the live dataset; expected names below are based on
#                the documented Calgary 311 schema and MUST be confirmed.
# DEPENDENCIES : none (base R)
# =============================================================================

# Socrata dataset identifiers ------------------------------------------------
SOCRATA_DOMAIN     <- "data.calgary.ca"
DATASET_311        <- "iahh-g8bj"   # 311 Service Requests (history predates 2016;
                                    # we ingest 2016-> via INGEST_START_DATE below)
DATASET_EQUITY     <- "xeek-u7v8"   # Calgary Equity Index Matrix (5-domain index
                                    # at CSA grain; TOTAL WEIGHTED SCORE per area)
DATASET_HOUSEHOLDS <- "msjx-5ygv"   # 2021 Federal Census Families and Households
                                    # by Community (total_private_households,
                                    # keyed by community_code -> 311 comm_code)

# Field map: internal_name = "socrata_api_field_name" -----------------------
# VERIFY with 01_discover_schema.R before trusting downstream metrics.
COLUMN_MAP <- c(
  request_id     = "service_request_id",
  requested_date = "requested_date",
  updated_date   = "updated_date",
  closed_date    = "closed_date",
  status         = "status_description",
  source         = "source",
  service_name   = "service_name",
  agency         = "agency_responsible",
  comm_code      = "comm_code",
  comm_name      = "comm_name",
  longitude      = "longitude",
  latitude       = "latitude"
)

# Status values treated as terminal (resolution complete) --------------------
# Authoritative vocabulary from dataset metadata (2026-06-12), full-table counts
# (all years, ~7.14M then; live full table is ~7.33M as of 2026-06-14 and grows):
#   Closed 6,958,249 | Duplicate (Closed) 110,737 | Open 68,580 |
#   Duplicate (Open) 1,942 | TO BE DELETED 103
# NB: these are full-table counts; the ingested store covers 2016-> only (~5.31M).
# Duplicate (Closed) is terminal. Whether duplicates belong in resolution-time
# metrics at all is an analytic decision (tracker task 9); TO BE DELETED rows
# should be excluded outright.
CLOSED_STATUSES  <- c("Closed", "Duplicate (Closed)")
EXCLUDE_STATUSES <- c("TO BE DELETED")

# Ingest window: earliest date worth pulling ---------------------------------
INGEST_START_DATE <- as.Date("2016-01-01")
