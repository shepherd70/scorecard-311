# =============================================================================
# PROJECT      : scorecard-311
# SCRIPT       : fn_model.R
# AUTHOR       : Travis Shepherd
# DATE         : 2026-07-07
# DESCRIPTION  : Predictive resolution-time layer (tracker task 30). Turns the
#                per-request survival frame into a model that estimates how long
#                a 311 request takes to resolve from LEAKAGE-SAFE, as-of-request
#                features: complaint type, time of year, neighbourhood context,
#                and intake channel. The headline output is a horizon probability
#                -- P(resolved within 7/30/90/180 days) -- read off the fitted
#                survival curve, which stays estimable under the heavy censoring
#                that makes a median NA exactly where the backlogs are worst.
# LOGIC        : Right-censored time-to-event, so the estimators are survival
#                regressions from the already-loaded `survival` package (no new
#                deps, matching the project's base-R-first ethos):
#                (1) parametric AFT (survreg) -- smooth S(t|x) in closed form, so
#                    horizon probabilities are a cheap vectorized transform of the
#                    linear predictor; publishes the predictions;
#                (2) Cox PH stratified by category (coxph + strata) -- per-category
#                    baseline hazard (the project's within-category ethos), read
#                    for hazard ratios and as a concordance cross-check.
#                The target is reused verbatim from prep_survival_frame(); scope
#                (responsiveness-only, winter restriction) mirrors 03/07 so the
#                model is trained on the same population the scorecard scores.
# LEAKAGE      : Any feature derived FROM resolution time is circular and banned
#                (LEAKAGE_COLS); build_model_frame() asserts none are present.
#                Neighbourhood enters via EXOGENOUS attributes (2021 equity /
#                household census, request-point centroid), never a slowness rank.
# POLITICS     : Mayor/council is confounded with time (one election in the span,
#                and COVID sits entirely in the pre-election period), so it is NOT
#                a covariate here. The change-point helpers below support the
#                separate interrupted-time-series study (12_resolution_changepoint.R)
#                that addresses it descriptively, never as a causal "mayor effect".
# DEPENDENCIES : dplyr, tidyr, purrr, lubridate, survival (via 00_setup.R)
# NOTE         : Roxygen @export tags are forward-looking for the planned
#                yyc.open package; these functions are source()d, not installed.
# =============================================================================

# Horizons (days) at which resolution probability is reported. 7/30/90/180 span
# "within a week" to "within half a year" -- the operationally meaningful SLA-ish
# checkpoints for field-service responses.
RESOLUTION_HORIZONS <- c(7L, 30L, 90L, 180L)

# Target-derived columns. Every one of these is computed FROM resolution time
# (or a rank of it), so using any as a predictor of resolution time is circular.
# build_model_frame() refuses to return a frame containing any of them.
LEAKAGE_COLS <- c(
  "t_days", "event",                                   # the label itself
  "km_median_days", "km_lcl", "km_ucl", "km_pctile",   # scorecard KM metrics
  "median_closed", "iqr_lo", "iqr_hi", "backlog_gap",
  "citywide_km_median", "distinguishable_from_citywide",
  "naive_median", "pct_open",                          # trend/cohort KM metrics
  "gi_star_z", "mean_pctile", "hotspot", "morans_i",   # spatial slowness ranks
  "rho", "median_km",                                  # demand-coupling outcome
  "median_age_days", "p90_age_days", "age_days",       # backlog aging (= target)
  "slope_days_per_yr", "delta_days"                    # trend slopes
)

# Calgary 2021 municipal election (Nenshi -> Gondek). The single administration
# change inside the 2016-> span; used only by the change-point helpers.
ELECTION_DATE <- as.Date("2021-10-18")

# Approximate acute-COVID window (public-health measures materially affecting
# municipal operations). Sits ENTIRELY before the election, which is precisely
# why an era dummy cannot separate "mayor" from "pandemic". Carried as an
# adjustment term in the ITS, with the residual-confounding caveat documented.
COVID_FROM <- as.Date("2020-03-01")
COVID_TO   <- as.Date("2022-05-01")

#' Assemble a leakage-safe per-request modelling frame
#'
#' Reuses prep_survival_frame() for the (t_days, event) target, applies the same
#' responsiveness scope + winter restriction as 03_build_metrics.R, then joins
#' EXOGENOUS neighbourhood context and engineers as-of-request temporal and load
#' features. Numeric context is median-imputed with an explicit missingness flag
#' so new-growth communities (no 2021 census base) are kept, not silently dropped.
#'
#' @param requests Tibble of raw requests rows (internal names), with at least
#'   request_id, requested_date, updated_date, closed_date, status, service_name,
#'   comm_name, comm_code, source.
#' @param equity Tibble equity_index (comm_name UPPER, equity_score) or NULL.
#' @param households Tibble community_households (comm_code, req_per_1k_hh_yr,
#'   avg_hh_size) or NULL.
#' @param spatial Tibble spatial_communities (comm_code, lon, lat) or NULL. Only
#'   the request-point centroid (lon/lat) is taken -- gi_star_z / mean_pctile are
#'   slowness ranks and are leakage, so they are never joined.
#' @param snapshot POSIXct censoring instant passed through to
#'   prep_survival_frame() (default: max updated/closed in the data).
#' @param drop_contact_us Logical. Drop the "311 Contact Us" pseudo-category, a
#'   non-closing contact log (~26k perpetually-open rows) that would bias horizon
#'   probabilities toward "never resolves". Default TRUE. See tracker task 25.
#' @param contact_us_name Character. The service_name to drop when
#'   drop_contact_us is TRUE.
#' @return Tibble: one row per in-scope request with the target (t_days, event),
#'   modelling features, and join keys. Asserts no LEAKAGE_COLS predictors remain.
#' @export
build_model_frame <- function(requests, equity = NULL, households = NULL,
                              spatial = NULL, snapshot = NULL,
                              drop_contact_us = TRUE,
                              contact_us_name = "311 Contact Us") {
  # Target + same scope as the scorecard (responsiveness-only, winter-restricted).
  surv <- prep_survival_frame(requests, snapshot = snapshot) |>
    dplyr::mutate(service_class = classify_service(service_name)) |>
    dplyr::filter(!service_class %in% RESPONSIVENESS_EXCLUDED_CLASSES,
                  !is.na(service_name), !is.na(comm_name))
  if (isTRUE(drop_contact_us)) {
    n0   <- nrow(surv)
    surv <- dplyr::filter(surv, service_name != contact_us_name)
    if (n0 - nrow(surv) > 0L) {
      message(format(n0 - nrow(surv), big.mark = ","),
              " '", contact_us_name, "' rows dropped (non-closing contact log).")
    }
  }
  seasonal_names <- {
    s <- detect_winter_seasonal(surv)
    s$service_name[s$is_winter_seasonal]
  }
  surv <- restrict_to_winter(surv, seasonal_names)

  # As-of-request temporal features (derived only from requested_dt -- no leakage).
  surv <- surv |>
    dplyr::mutate(
      .mon      = lubridate::month(requested_dt),
      month_sin = sinpi(2 * .mon / 12),
      month_cos = cospi(2 * .mon / 12),
      is_weekend = as.integer(lubridate::wday(requested_dt) %in% c(1L, 7L)),
      req_year  = lubridate::year(requested_dt),
      cohort_month = format(requested_dt, "%Y-%m")
    )
  # Centre the year on the frame so the linear trend term is well-conditioned.
  surv$year_c <- surv$req_year - stats::median(surv$req_year, na.rm = TRUE)

  # As-of monthly load: how many requests of this category arrived that month.
  # Arrival volume, known by request time -- a congestion proxy, not an outcome.
  load <- surv |>
    dplyr::count(service_name, cohort_month, name = "inflow")
  surv <- surv |>
    dplyr::left_join(load, by = c("service_name", "cohort_month")) |>
    dplyr::mutate(log_inflow = log1p(inflow))

  # Exogenous neighbourhood context. Uppercased keys match the overlay tables.
  surv <- surv |>
    dplyr::mutate(comm_key  = toupper(trimws(comm_name)),
                  comm_ckey = toupper(trimws(comm_code)))
  if (!is.null(equity)) {
    eq <- equity |>
      dplyr::transmute(comm_key = toupper(trimws(comm_name)), equity_score)
    surv <- dplyr::left_join(surv, eq, by = "comm_key")
  } else surv$equity_score <- NA_real_
  if (!is.null(households)) {
    hh <- households |>
      dplyr::transmute(comm_ckey = toupper(trimws(comm_code)),
                       req_per_1k_hh_yr, avg_hh_size)
    surv <- dplyr::left_join(surv, hh, by = "comm_ckey")
  } else { surv$req_per_1k_hh_yr <- NA_real_; surv$avg_hh_size <- NA_real_ }
  if (!is.null(spatial)) {
    sp <- spatial |>
      dplyr::transmute(comm_ckey = toupper(trimws(comm_code)),
                       centroid_lon = lon, centroid_lat = lat)
    surv <- dplyr::left_join(surv, sp, by = "comm_ckey")
  } else { surv$centroid_lon <- NA_real_; surv$centroid_lat <- NA_real_ }

  # Median-impute numeric context + keep an explicit missingness flag so
  # new-growth communities (no 2021 base) stay in the model rather than dropping.
  num_ctx <- c("equity_score", "req_per_1k_hh_yr", "avg_hh_size",
               "centroid_lon", "centroid_lat")
  surv$ctx_missing <- as.integer(
    is.na(surv$equity_score) | is.na(surv$req_per_1k_hh_yr))
  for (col in num_ctx) {
    med <- stats::median(surv[[col]], na.rm = TRUE)
    if (is.na(med)) med <- 0
    surv[[col]][is.na(surv[[col]])] <- med
  }

  # Model-safe time: survreg needs strictly positive times (log scale); a
  # same-day closure is t_days == 0. Floor at half a day. Target/event untouched.
  surv$t_model <- pmax(surv$t_days, 0.5)

  # Factor predictors (drop unused levels so predict() is well-defined).
  surv$service_name <- factor(surv$service_name)
  surv$source       <- factor(ifelse(is.na(surv$source), "(unknown)", surv$source))

  out <- surv |>
    dplyr::select(
      request_id, requested_dt, cohort_month, req_year,
      t_days, event, t_model,                       # target (+ model-safe time)
      service_name, service_class, comm_name, comm_code, comm_key,
      month_sin, month_cos, is_weekend, year_c, source, log_inflow, inflow,
      equity_score, req_per_1k_hh_yr, avg_hh_size,
      centroid_lon, centroid_lat, ctx_missing, season_scope
    )

  # Leakage guard: no target-derived column may be used as a PREDICTOR. t_days /
  # event are the label and are exempt (they are the Surv() response, not a RHS
  # term); everything else on the deny-list must be absent.
  banned <- setdiff(LEAKAGE_COLS, c("t_days", "event"))
  offend <- intersect(banned, names(out))
  if (length(offend) > 0L) {
    stop("Leakage: target-derived column(s) present as predictors: ",
         paste(offend, collapse = ", "), call. = FALSE)
  }
  out
}

#' Predictor terms for the resolution-time models
#'
#' Central RHS so the AFT and Cox fits stay in sync. Complaint type enters as a
#' stratum for Cox (own baseline hazard per category, the within-category ethos)
#' and as a factor covariate for AFT.
#'
#' @param for_cox Logical. TRUE -> service_name as strata(); FALSE -> as a factor
#'   covariate.
#' @return Character scalar: the model formula right-hand side.
#' @export
model_rhs <- function(for_cox = FALSE) {
  shared <- c("month_sin", "month_cos", "is_weekend", "year_c", "source",
              "equity_score", "req_per_1k_hh_yr", "avg_hh_size",
              "centroid_lon", "centroid_lat", "ctx_missing", "log_inflow")
  type <- if (for_cox) "strata(service_name)" else "service_name"
  paste(c(type, shared), collapse = " + ")
}

#' Fit the parametric AFT resolution-time model
#'
#' @param frame Tibble from build_model_frame().
#' @param dist survreg distribution: "lognormal", "loglogistic", or "weibull".
#'   Compare by AIC + calibration; lognormal/loglogistic usually fit the long
#'   right tail of municipal service times better than weibull.
#' @return A survreg fit (its $dist and $scale drive the closed-form horizon
#'   probabilities in horizon_probs_aft()).
#' @export
fit_aft <- function(frame, dist = "lognormal") {
  f <- stats::as.formula(paste("survival::Surv(t_model, event) ~", model_rhs(FALSE)))
  survival::survreg(f, data = frame, dist = dist)
}

#' Fit the category-stratified Cox PH resolution-time model
#'
#' @param frame Tibble from build_model_frame().
#' @param use_frailty Logical. Add a community random effect (frailty(comm_name)).
#'   Default FALSE -- neighbourhood already enters via exogenous attributes, and
#'   frailty over ~300 communities on millions of rows is slow/fragile.
#' @return A coxph fit. Hazard ratios = exp(coef); higher hazard = faster closure.
#' @export
fit_cox <- function(frame, use_frailty = FALSE) {
  rhs <- model_rhs(TRUE)
  if (isTRUE(use_frailty)) rhs <- paste(rhs, "+ frailty(comm_name)")
  f <- stats::as.formula(paste("survival::Surv(t_model, event) ~", rhs))
  survival::coxph(f, data = frame)
}

#' Aliased-coefficient-safe AFT linear predictor
#'
#' predict.survreg(type = "lp") computes X %*% coef, so a single aliased (NA)
#' coefficient -- e.g. a context column that is constant or collinear in the
#' training frame -- turns EVERY newdata prediction into NA, even though survreg
#' itself just drops the aliased column in-sample. Rebuild the linear predictor
#' from the model matrix using only the estimable coefficients, matching the
#' fit's own linear.predictors.
#'
#' @param fit survreg fit from fit_aft().
#' @param newdata Tibble of rows to predict.
#' @return Numeric vector: the linear predictor eta for each row.
#' @export
aft_lp <- function(fit, newdata) {
  beta <- stats::coef(fit)
  ok   <- !is.na(beta)
  if (!all(ok)) {
    warning("Aliased AFT coefficient(s) dropped from the linear predictor ",
            "(collinear/constant in training): ",
            paste(names(beta)[!ok], collapse = ", "), call. = FALSE)
  }
  tt <- stats::delete.response(stats::terms(fit))
  mf <- stats::model.frame(tt, data = newdata, xlev = fit$xlevels,
                           na.action = stats::na.pass)
  X  <- stats::model.matrix(tt, mf, contrasts.arg = fit$contrasts)
  as.numeric(X[, names(beta)[ok], drop = FALSE] %*% beta[ok])
}

#' AFT survival function S(t | x), in closed form
#'
#' Exact, vectorized S(t|x) from the linear predictor and scale of a fitted
#' survreg, for the three log-location distributions this layer compares. Avoids
#' any dependency on flexsurv: the standard error CDF gives S directly.
#'
#' @param fit survreg fit from fit_aft().
#' @param newdata Tibble of rows to predict.
#' @param times Numeric vector of horizons (days, > 0).
#' @return Numeric matrix nrow(newdata) x length(times) of S(t|x).
#' @export
aft_survival <- function(fit, newdata, times) {
  eta   <- aft_lp(fit, newdata)
  scale <- fit$scale
  dist  <- fit$dist
  z <- outer(eta, log(times), function(e, lt) (lt - e) / scale)  # (n x k)
  s <- switch(dist,
    lognormal   = 1 - stats::pnorm(z),
    loglogistic = 1 - stats::plogis(z),
    weibull     = exp(-exp(z)),
    exponential = exp(-exp(z)),
    stop("Unsupported AFT dist for closed-form survival: ", dist))
  matrix(s, nrow = length(eta), dimnames = list(NULL, paste0("t", times)))
}

#' Horizon resolution probabilities P(resolved <= H | x) from an AFT fit
#'
#' @param fit survreg fit from fit_aft().
#' @param newdata Tibble of rows to predict.
#' @param horizons Numeric vector of day horizons. Default RESOLUTION_HORIZONS.
#' @return Numeric matrix nrow(newdata) x length(horizons); columns p_le_<H>.
#' @export
horizon_probs_aft <- function(fit, newdata, horizons = RESOLUTION_HORIZONS) {
  s <- aft_survival(fit, newdata, horizons)
  p <- 1 - s
  colnames(p) <- paste0("p_le_", horizons)
  p
}

#' AFT model-based predicted median resolution time (days)
#'
#' Always defined (parametric), unlike the KM median which is NA where >50% of a
#' segment stays open. Report alongside horizon probabilities, clearly labelled
#' as a model estimate.
#'
#' @param fit survreg fit from fit_aft().
#' @param newdata Tibble of rows to predict.
#' @return Numeric vector of predicted medians (days).
#' @export
aft_median <- function(fit, newdata) {
  # Closed form (t_p = exp(eta + scale * q_err(p)), p = 0.5) on the aliased-safe
  # linear predictor; predict(type = "quantile") has the same NA-coefficient
  # failure mode as type = "lp".
  q0 <- switch(fit$dist,
    lognormal   = 0,
    loglogistic = 0,
    weibull     = log(log(2)),
    exponential = log(log(2)),
    stop("Unsupported AFT dist for closed-form median: ", fit$dist))
  exp(aft_lp(fit, newdata) + fit$scale * q0)
}

#' Nonparametric P(resolved <= horizon) via Kaplan-Meier
#'
#' The honest OBSERVED resolution share at a horizon for a set of requests,
#' censoring-aware. Used for the ITS outcome and for calibrating model predictions
#' against reality.
#'
#' @param t_days Numeric vector of times (closure or censoring), in days.
#' @param event Integer vector, 1 = closed, 0 = censored.
#' @param horizon Numeric scalar day horizon.
#' @return Numeric scalar in [0,1], or NA if no events.
#' @export
km_resolved_by <- function(t_days, event, horizon) {
  if (length(t_days) == 0L || sum(event) == 0L) return(NA_real_)
  fit <- survival::survfit(survival::Surv(t_days, event) ~ 1)
  s   <- summary(fit, times = horizon, extend = TRUE)$surv
  if (length(s) == 0L) return(NA_real_)
  1 - s[1]
}

#' Harrell's C-index (concordance) for a predicted risk score
#'
#' Thin wrapper on survival::concordance(). `risk` must increase with the hazard
#' of early closure (higher risk = expected sooner). For AFT pass the NEGATED
#' linear predictor (higher eta = longer time = lower risk).
#'
#' @param time Numeric vector of times.
#' @param event Integer vector (1 = closed, 0 = censored).
#' @param risk Numeric vector, higher = expected to resolve sooner.
#' @return Numeric scalar C in [0,1] (0.5 = no discrimination).
#' @export
harrell_c <- function(time, event, risk) {
  d <- data.frame(time = time, event = event, risk = risk)
  d <- d[stats::complete.cases(d), ]
  if (nrow(d) < 2L || sum(d$event) == 0L) return(NA_real_)
  as.numeric(survival::concordance(
    survival::Surv(time, event) ~ risk, data = d)$concordance)
}

#' Calibration of predicted horizon probabilities against observed KM
#'
#' Bins rows by predicted P(resolved <= horizon) into quantile groups and, within
#' each bin, compares the mean predicted probability to the KM-estimated observed
#' resolution share at the horizon. A well-calibrated model tracks the diagonal.
#'
#' @param prob Numeric vector of predicted P(resolved <= horizon).
#' @param t_days Numeric vector of observed times.
#' @param event Integer vector (1 = closed, 0 = censored).
#' @param horizon Numeric scalar horizon (days).
#' @param bins Integer number of quantile bins. Default 10.
#' @return Tibble: bin, n, mean_predicted, observed_km (per bin).
#' @export
calibration_table <- function(prob, t_days, event, horizon, bins = 10L) {
  ok <- stats::complete.cases(prob, t_days, event)
  prob <- prob[ok]; t_days <- t_days[ok]; event <- event[ok]
  br  <- stats::quantile(prob, probs = seq(0, 1, length.out = bins + 1L),
                         na.rm = TRUE, names = FALSE)
  br  <- unique(br)
  if (length(br) < 2L) return(dplyr::tibble())
  grp <- cut(prob, breaks = br, include.lowest = TRUE, labels = FALSE)
  dplyr::tibble(bin = grp, prob = prob, t_days = t_days, event = event) |>
    dplyr::summarise(
      n              = dplyr::n(),
      mean_predicted = mean(prob),
      observed_km    = km_resolved_by(t_days, event, horizon),
      .by = bin
    ) |>
    dplyr::arrange(bin)
}

#' Monthly pooled resolution-rate series for the change-point study
#'
#' One row per request-month cohort: the KM-estimated share resolved within
#' `horizon` days. Immature recent months (< horizon + buffer of follow-up) and
#' thin months are dropped so the series is not biased by censoring. This is the
#' ITS outcome -- always defined (unlike a monthly KM median) and on the same
#' horizon-probability scale as the predictive model.
#'
#' @param surv_df Tibble from prep_survival_frame() over the full 2016-> frame,
#'   already scoped to responsiveness (+ winter restriction) as in 07_trends.R.
#' @param snapshot POSIXct censoring instant (to compute month maturity).
#' @param horizon Numeric scalar horizon (days). Default 90.
#' @param min_followup_days Numeric. A month must be at least this old at the
#'   snapshot to be included. Default horizon + 30 (a month of settle time).
#' @param min_cohort Integer minimum requests in a month. Default 200.
#' @return Tibble: cohort_month, month_date, n, p_resolved_km, plus time_index,
#'   post, months_since_post, covid, and harmonic seasonal terms, sorted by month.
#' @export
monthly_resolution_series <- function(surv_df, snapshot,
                                       horizon = 90,
                                       min_followup_days = horizon + 30,
                                       min_cohort = 200L) {
  snap <- as.Date(snapshot)
  base <- surv_df |>
    dplyr::filter(!is.na(requested_dt)) |>
    dplyr::mutate(cohort_month = format(requested_dt, "%Y-%m")) |>
    tidyr::nest(.by = cohort_month) |>
    dplyr::mutate(
      month_date = as.Date(paste0(cohort_month, "-01")),
      n          = purrr::map_int(data, nrow),
      p_resolved_km = purrr::map_dbl(data,
                        ~ km_resolved_by(.x$t_days, .x$event, horizon))
    ) |>
    dplyr::select(-data) |>
    dplyr::filter(
      n >= min_cohort,
      !is.na(p_resolved_km),
      as.numeric(snap - month_date) >= min_followup_days
    ) |>
    dplyr::arrange(month_date)

  em <- as.Date(format(ELECTION_DATE, "%Y-%m-01"))
  base |>
    dplyr::mutate(
      time_index       = as.integer(round(
                           (as.numeric(month_date) - min(as.numeric(month_date))) / 30.44)),
      post             = as.integer(month_date >= em),
      months_since_post = pmax(0L, as.integer(round(
                           (as.numeric(month_date) - as.numeric(em)) / 30.44))) * post,
      covid            = as.integer(month_date >= COVID_FROM & month_date < COVID_TO),
      m_sin            = sinpi(2 * lubridate::month(month_date) / 12),
      m_cos            = cospi(2 * lubridate::month(month_date) / 12)
    )
}

#' Fit the interrupted-time-series change-point model
#'
#' Segmented regression of the monthly resolution rate on a linear trend, a step
#' and slope change at the election, harmonic seasonality, and a COVID adjustment.
#' The step (`post`) and slope-change (`months_since_post`) coefficients are the
#' level/trend shifts associated with the administration transition. This is
#' DESCRIPTIVE: COVID sits entirely in the pre-election period and cannot be
#' fully separated, so the estimate is "change around the transition", never a
#' causal mayor effect. OLS with a documented residual-autocorrelation caveat
#' (a HAC/Newey-West SE would need a new dependency; kept base-R by design).
#'
#' @param series Tibble from monthly_resolution_series().
#' @return Tibble: term, estimate, conf_low, conf_high, std_error, p_value.
#' @export
fit_changepoint_its <- function(series) {
  fit <- stats::lm(
    p_resolved_km ~ time_index + post + months_since_post + covid + m_sin + m_cos,
    data = series)
  ci <- stats::confint(fit)
  sm <- summary(fit)$coefficients
  dplyr::tibble(
    term      = rownames(sm),
    estimate  = sm[, "Estimate"],
    std_error = sm[, "Std. Error"],
    conf_low  = ci[, 1],
    conf_high = ci[, 2],
    p_value   = sm[, "Pr(>|t|)"]
  )
}
