# =============================================================================
# PROJECT : scorecard-311  |  MODULE: spatial hot-spots (tracker task 26)
# Does slowness cluster geographically? Global Moran's I value boxes, a Getis-Ord
# Gi* hot/cold-spot map of community centroids, a sortable community table, and a
# per-category Moran's I table. Reads precomputed spatial_* tables.
# =============================================================================

mod_spatial_ui <- function(id) {
  ns <- NS(id)
  tagList(
    bslib::layout_columns(
      fill = FALSE,
      bslib::value_box("Global Moran's I", textOutput(ns("moran")), theme = "primary"),
      bslib::value_box("Significance",     textOutput(ns("sig")),   theme = "secondary"),
      bslib::value_box("Hot / cold spots", textOutput(ns("spots")), theme = "info")
    ),
    bslib::card(
      bslib::card_header("Community hot-spots (Getis–Ord Gi*): red = slow cluster, blue = fast"),
      plotOutput(ns("map"), height = "460px")
    ),
    bslib::layout_columns(
      bslib::card(
        bslib::card_header("Communities by Gi* (slowness clustering)"),
        DT::DTOutput(ns("communities"))
      ),
      bslib::card(
        bslib::card_header("Per-category spatial clustering (Moran's I)"),
        DT::DTOutput(ns("autocorr"))
      )
    )
  )
}

mod_spatial_server <- function(id) {
  moduleServer(id, function(input, output, session) {

    output$moran <- renderText({
      if (is.null(spatial_overall)) return("n/a")
      sprintf("%.3f", spatial_overall$morans_i[1])
    })
    output$sig <- renderText({
      if (is.null(spatial_overall)) return("n/a")
      sprintf("z = %.1f, p = %.1e", spatial_overall$z[1], spatial_overall$p_value[1])
    })
    output$spots <- renderText({
      if (is.null(spatial_communities)) return("n/a")
      sprintf("%d hot / %d cold",
              sum(spatial_communities$hotspot == "hot (slow cluster)"),
              sum(spatial_communities$hotspot == "cold (fast cluster)"))
    })

    output$map <- renderPlot({
      validate(need(!is.null(spatial_communities), "Run R/10_spatial.R."))
      d <- spatial_communities
      cols <- ifelse(d$hotspot == "hot (slow cluster)",  "#d6391f",
              ifelse(d$hotspot == "cold (fast cluster)", "#2b6cb0", "#9aa6b8"))
      op <- par(mar = c(4, 4, 1, 1)); on.exit(par(op))
      plot(d$lon, d$lat, pch = 19, col = cols, cex = 1.1, asp = 1.4,
           xlab = "Longitude", ylab = "Latitude", panel.first = grid())
      legend("topright", bty = "n", pch = 19, col = c("#d6391f", "#9aa6b8", "#2b6cb0"),
             legend = c("hot (slow cluster)", "none", "cold (fast cluster)"))
    })

    output$communities <- DT::renderDT({
      validate(need(!is.null(spatial_communities), "Run R/10_spatial.R."))
      d <- spatial_communities |>
        dplyr::transmute(
          Community = comm_name, `Scored cats` = n_cells,
          `Mean rank` = round(mean_pctile, 2),
          `Gi* z` = round(gi_star_z, 2), Hotspot = hotspot)
      DT::datatable(d, rownames = FALSE, style = "bootstrap5",
                    options = list(pageLength = 12, order = list(list(3, "desc"))))
    })

    output$autocorr <- DT::renderDT({
      validate(need(!is.null(spatial_autocorr), "Run R/10_spatial.R."))
      d <- spatial_autocorr |>
        dplyr::transmute(
          Category = service_name, Communities = n_comm,
          `Moran's I` = round(morans_i, 2), `z` = round(z, 1),
          `p` = signif(p_value, 2))
      DT::datatable(d, rownames = FALSE, style = "bootstrap5",
                    options = list(pageLength = 12, order = list(list(2, "desc"))))
    })
  })
}
