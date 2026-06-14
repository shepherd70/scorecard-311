# =============================================================================
# PROJECT : scorecard-311  |  shiny/server.R  (tracker task 14)
# Wires the module servers. All data access + shared logic lives in global.R.
# =============================================================================

server <- function(input, output, session) {
  mod_citywide_ranking_server("rank")
  mod_community_detail_server("detail")
}
