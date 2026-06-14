# =============================================================================
# PROJECT : scorecard-311  |  shiny/ui.R  (tracker task 14: dark-panel scaffold)
# Module-based navbar app on a dark bslib theme. Panels delegate to the
# citywide-ranking and community-detail modules.
# =============================================================================

ui <- bslib::page_navbar(
  title = "Calgary 311 — Responsiveness Scorecard",
  theme = bslib::bs_theme(version = 5, bootswatch = "darkly",
                          primary = "#4fc3f7"),
  fillable = TRUE,

  bslib::nav_panel("Citywide ranking",  mod_citywide_ranking_ui("rank")),
  bslib::nav_panel("Community detail",  mod_community_detail_ui("detail")),

  bslib::nav_spacer(),
  bslib::nav_item(
    tags$span(class = "navbar-text small",
              "KM = censoring-aware median · within-category · n ≥ 30 scored")
  )
)
