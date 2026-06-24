# =============================================================================
# PROJECT      : scorecard-311
# SCRIPT       : test_classify.R
# AUTHOR       : Travis Shepherd
# DATE         : 2026-06-14
# DESCRIPTION  : Tests for classify_service() (config/service_classes.R), the
#                request-type exclusion policy for tracker task 9.
#                Run: Rscript tests/test_classify.R (from project root)
# LOGIC        : T1 each class label is assigned for representative names
#                T2 genuine responsiveness (incl. fast services) is KEPT
#                T3 over-capture regression guards: names containing
#                   New/Installation that are NOT capital stay responsiveness
#                T4 NA and vectorization: length preserved, NA -> responsiveness
# DEPENDENCIES : none (base R)
# =============================================================================
source(file.path("config", "service_classes.R"))

eq <- function(name, expected) {
  got <- classify_service(name)
  if (!identical(got, expected)) {
    stop(sprintf("classify_service(%s) = %s, expected %s",
                 shQuote(name), shQuote(got), shQuote(expected)))
  }
}

# T1 -- representative member of each class -----------------------------------
eq("Roads - Pothole Maintenance",              "responsiveness")
eq("AT - Property Tax Account Inquiry",        "informational")
eq("Community Safety - Information Request",   "informational")
eq("Roads - Employee Complaint - Compliment",  "feedback")
eq("CT AC - Trip Feedback - CTA",              "feedback")
eq("311 Contact Us",                           "channel")  # non-closing contact channel (task 25)
eq("Customer Service - Contact Us",            "channel")  # breadth: any '... Contact Us' is a channel
eq("Active Living Program Application",        "application")
eq("Roads - Safety and Education",             "application")
eq("RSP - Subsidized Programs - Fair Entry",   "application")  # subsidy enrolment
eq("DBBS - RIM - Property Research",           "informational")
eq("CBS - RIM - Property Research",            "informational")
eq("Finance - ONLINE Property Tax Document Request",  "informational")
eq("AT - Property Tax Bill and Statement Request",    "informational")
eq("Roads - NEW Signal, Left Turn or Pedestrian Light Request", "capital")
eq("Roads - Sidewalk Installation and Accessibility",           "capital")
eq("ZZZ Business Safety - Business Licence Concern", "deprecated")
eq("Z - OLD - WATS - Construction Inquiry",    "deprecated")

# T2 -- genuine responsiveness, including legitimately fast services ----------
eq("WRS - Cart Management",         "responsiveness")
eq("Bylaw - Snow and Ice on Sidewalk", "responsiveness")
eq("WATS - Sewage Back-up",         "responsiveness")
eq("Roads - Dead Animal Pick-Up",   "responsiveness")
eq("Roads - Streetlight Maintenance", "responsiveness")

# T3 -- over-capture regression guards ----------------------------------------
# These contain New/Installation/Construction but are fast services or
# inspections, NOT multi-year capital works. They must stay responsiveness.
eq("WRS - New Service - Carts",               "responsiveness")  # cart delivery
eq("CBS Inspection - SCP - New Home",         "responsiveness")  # fast inspection
eq("PSD - Backlane Paving Construction",      "responsiveness")
eq("CBS Inspection - Gas Fireplace Installation", "responsiveness")
# 'Contact' WITHOUT the 'Contact Us' phrase must stay responsiveness
# (guards against a future over-broad channel pattern).
eq("WRS - Contact for Bulk Item Pickup",      "responsiveness")

# T4 -- NA handling and vectorization -----------------------------------------
v <- c("Roads - Pothole Maintenance", NA, "AT - Property Tax Account Inquiry")
out <- classify_service(v)
stopifnot(length(out) == 3L,
          identical(out, c("responsiveness", "responsiveness", "informational")))

# every label produced must be a declared level
stopifnot(all(classify_service(v) %in% SERVICE_CLASS_LEVELS))

cat("ALL CLASSIFICATION TESTS PASSED\n")
