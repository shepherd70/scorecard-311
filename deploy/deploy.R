# =============================================================================
# PROJECT      : scorecard-311
# SCRIPT       : deploy/deploy.R
# AUTHOR       : Travis Shepherd
# DATE         : 2026-06-20
# DESCRIPTION  : Publishes the dashboard to shinyapps.io (tracker task 22).
#                Bundles ONLY the files the app needs (app.R, the shared config /
#                metric code it sources, the shiny/ app, and the SLIM deploy DB)
#                -- never the ~1.9 GB full store. See deploy/DEPLOY.md.
# PREREQS      : 1. shinyapps.io account + token configured once via
#                   rsconnect::setAccountInfo(name=, token=, secret=)
#                2. Rscript deploy/build_deploy_db.R   (creates the slim DB)
# RUN          : Rscript deploy/deploy.R               (from the project root)
# =============================================================================

if (!requireNamespace("rsconnect", quietly = TRUE)) {
  stop("Install rsconnect first: install.packages('rsconnect')")
}
root <- here::here()
setwd(root)

deploy_db <- file.path("data", "processed", "yyc311_deploy.sqlite")
if (!file.exists(deploy_db)) {
  stop("Slim deploy DB missing -- run: Rscript deploy/build_deploy_db.R")
}

# Explicit allow-list so the full store / renv / docs / tests never get bundled.
app_files <- c(
  "app.R",
  list.files("config", pattern = "\\.R$", full.names = TRUE),  # sourced vocab/policy
  file.path("R", "fn", "fn_metrics.R"),                        # only fn the app uses
  list.files("shiny", recursive = TRUE, full.names = TRUE),    # the app itself
  deploy_db
)
app_files <- gsub("\\\\", "/", app_files)

message("Bundling ", length(app_files), " files (incl. ",
        round(file.info(deploy_db)$size / 1024^2), " MB slim DB). Deploying ...")

rsconnect::deployApp(
  appDir        = root,
  appFiles      = app_files,
  appPrimaryDoc = "app.R",
  appName       = "calgary-311-scorecard",
  appTitle      = "Calgary 311 - Responsiveness Scorecard",
  forceUpdate   = TRUE
)
