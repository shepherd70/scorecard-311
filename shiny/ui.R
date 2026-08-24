# =============================================================================
# PROJECT : scorecard-311  |  shiny/ui.R  (tracker task 14: dark-panel scaffold)
# Module-based navbar app on a dark bslib theme. Panels delegate to the
# citywide-ranking and community-detail modules.
# =============================================================================

ui <- bslib::page_navbar(
  title = "Calgary 311 Response Times",
  theme = bslib::bs_theme(version = 5, bootswatch = "darkly",
                          primary = "#4fc3f7"),
  fillable = TRUE,

  bslib::nav_panel("Citywide ranking",  mod_citywide_ranking_ui("rank")),
  bslib::nav_panel("Community detail",  mod_community_detail_ui("detail")),
  bslib::nav_menu(
    "Extended analysis",
    bslib::nav_panel("Over time",         mod_trends_ui("trends")),
    bslib::nav_panel("Demand vs. load",   mod_coupling_ui("coupling")),
    bslib::nav_panel("Open backlog",      mod_backlog_ui("backlog")),
    bslib::nav_panel("Spatial hot-spots", mod_spatial_ui("spatial"))
  ),

  bslib::nav_spacer(),
  bslib::nav_item(
    tags$span(class = "navbar-text small",
              "KM = censoring-aware median · within-category · n ≥ 30 scored")
  ),

  # Open Government Licence attribution (required on anything published).
  footer = tags$div(
    class = "small text-muted px-3 py-2",
    style = "border-top: 1px solid rgba(255,255,255,.1);",
    HTML(paste0(
      "Contains information licensed under the ",
      "<a href='https://data.calgary.ca/stories/s/Open-Calgary-Terms-of-Use/u45n-7awa' ",
      "target='_blank' rel='noopener'>Open Government Licence – City of Calgary</a>. ",
      "Source: 311 Service Requests (<code>iahh-g8bj</code>), data.calgary.ca. ",
      "Not affiliated with or endorsed by The City of Calgary. ",
      "Descriptive measurement, not a rating: this reports how long requests ",
      "take to close, not a score against a target."))
  )
)
