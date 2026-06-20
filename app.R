# =============================================================================
# PROJECT : scorecard-311  |  app.R  (shinyapps.io deployment entrypoint, task 22)
# The dashboard lives in shiny/ but sources shared code in config/ and R/fn/, so
# the deploy bundle is rooted at the project directory (those stay siblings).
# We hand the bundle root to global.R via an option rather than relying on
# here::here() resolving on the server. Locally, runApp("shiny") still works
# (global.R falls back to here::here() when the option is unset).
# =============================================================================
options(scorecard311.root = getwd())
source("shiny/global.R")     # data, helpers, sources the modules
source("shiny/ui.R")         # defines `ui`
source("shiny/server.R")     # defines `server`
shiny::shinyApp(ui, server)
