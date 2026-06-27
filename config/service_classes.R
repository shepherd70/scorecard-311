# =============================================================================
# PROJECT      : scorecard-311
# SCRIPT       : service_classes.R
# AUTHOR       : Travis Shepherd
# DATE         : 2026-06-14
# DESCRIPTION  : Classifies each 311 service_name into a request CLASS so the
#                responsiveness scorecard can exclude request types that are
#                not field-service responses. The scorecard answers "how fast
#                does the City fix a reported problem"; categories that are
#                inquiries, feedback, applications, multi-year capital works,
#                or dead/renamed stubs answer a different question and would
#                distort within-category comparisons and citywide baselines.
# LOGIC        : classify_service() applies ORDERED, first-match-wins regex
#                rules to the service_name string and returns one class label.
#                Classification is by the NATURE of the request (its name),
#                NOT by its resolution time -- excluding on the outcome we are
#                trying to measure would be circular. The two timing-driven
#                observations (capital is slow, admin is instant) only MOTIVATE
#                the rules; the rules themselves are semantic.
#                Default policy: keep `responsiveness`, exclude everything else
#                (RESPONSIVENESS_EXCLUDED_CLASSES). Edit the patterns or that
#                vector to change the policy in one place.
# CAVEAT       : Pattern-based, so borderline names can be misclassified. The
#                rules are deliberately CONSERVATIVE -- ambiguous names stay
#                `responsiveness` (we exclude only confident non-responses).
#                03_build_metrics.R writes output/service_classification.csv as
#                an auditable record of every service_name -> class for review.
# DEPENDENCIES : none (base R: grepl with perl=TRUE)
# =============================================================================

# Ordered rules: (label, pattern, ignore_case). First match wins, so list the
# most dominant signal first. `why` documents the rationale for each rule.
SERVICE_CLASS_RULES <- list(
  list(label = "deprecated",
       pattern = "^\\s*Z+\\b|^\\s*ZZZ|\\bOLD\\b",
       ic = TRUE,
       why = "Renamed/retired stub categories (Z-, ZZZ, 'OLD'); not live."),
  list(label = "feedback",
       pattern = "Compliment|Feedback|Recognition|Thank You|Chatbot|Dashboard Feedback",
       ic = TRUE,
       why = "Compliments, complaints-about-staff, and feedback channels -- not a service request."),
  list(label = "application",
       pattern = "Application|Booking|Registration\\b|\\bEducation\\b|Program Application|Subsidized",
       ic = TRUE,
       why = "Program/event applications, bookings, registrations, education initiatives, subsidy enrolment (Fair Entry) -- enrolment, not problem response."),
  list(label = "informational",
       pattern = paste0("Inquir|Information|\\bAccount|eBill|TIPP|Billing|Accounts Payable|Census|Code Inquiry",
                        "|\\bRIM\\b|Property Research|Property Tax.*(?:Document|Bill|Statement|Charge)",
                        "|Contact Us"),
       ic = TRUE,
       why = paste0("Inquiries, information requests, records research (RIM/property research), ",
                    "tax/billing account & document handling, and the general '311 Contact Us' ",
                    "intake channel -- answering a question, retrieving a record, or logging a ",
                    "contact, not fixing a problem. '311 Contact Us' is a non-closing channel ",
                    "(98% open >1yr) that otherwise inflated the open-backlog (~39% of open ",
                    "requests) and responsiveness frames; classified by NATURE (a contact ",
                    "channel), not by its (non-)resolution time. The pattern requires 'Contact ",
                    "Us' (not bare 'Contact') so it cannot capture field services.")),
  # capital: deliberately NARROW. NEW is case-sensitive (the City's uppercase
  # convention for new-asset install requests). Fast inspections that merely
  # contain 'New'/'Installation' (e.g. 'New Home' inspections) stay
  # responsiveness on purpose.
  list(label = "capital",
       pattern = "NEW Signal|Sidewalk Installation and Accessibility|Bike Rack Request - NEW",
       ic = FALSE,
       why = "Multi-year capital/new-asset construction (e.g. new traffic signals); lead times are not responsiveness SLAs.")
)

#' Classify 311 service_name strings into request classes
#'
#' @param service_name Character vector of raw service_name values.
#' @return Character vector of class labels, same length; "responsiveness" for
#'   anything no rule matches (and for NA service_name).
classify_service <- function(service_name) {
  cls   <- rep("responsiveness", length(service_name))
  unset <- !is.na(service_name)            # NA names stay "responsiveness"
  x     <- ifelse(is.na(service_name), "", service_name)
  for (r in SERVICE_CLASS_RULES) {
    hit <- unset & grepl(r$pattern, x, ignore.case = r$ic, perl = TRUE)
    cls[hit]   <- r$label
    unset[hit] <- FALSE
  }
  cls
}

# All class labels (responsiveness first), and the exclusion policy. To keep a
# class in the scorecard (e.g. report capital separately), remove it here.
SERVICE_CLASS_LEVELS <- c("responsiveness",
                          vapply(SERVICE_CLASS_RULES, `[[`, "", "label"))
RESPONSIVENESS_EXCLUDED_CLASSES <- c("informational", "application",
                                     "feedback", "capital", "deprecated")
