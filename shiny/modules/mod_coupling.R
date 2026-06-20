# =============================================================================
# PROJECT : scorecard-311  |  MODULE: demand-responsiveness coupling (task 24)
# Does the City slow down when busy? Pooled headline value boxes, a per-category
# scatter of monthly inflow vs cohort KM median, and a sortable per-category
# Spearman table. Reads precomputed demand_coupling* tables.
# =============================================================================

mod_coupling_ui <- function(id) {
  ns <- NS(id)
  cats <- if (!is.null(demand_coupling)) demand_coupling$service_name[order(-demand_coupling$rho)] else character(0)
  bslib::layout_sidebar(
    sidebar = bslib::sidebar(
      title = "Category",
      selectInput(ns("category"), "Service category (scatter)", choices = cats,
                  selected = if (length(cats)) cats[1] else NULL),
      helpText("Each point is one month: request inflow vs that cohort's KM",
               "median. Positive slope = busier months resolve slower.")
    ),
    bslib::layout_columns(
      fill = FALSE,
      bslib::value_box("Pooled coupling rho", textOutput(ns("pooled_rho")), theme = "primary"),
      bslib::value_box("Categories positive", textOutput(ns("pct_pos")),    theme = "secondary"),
      bslib::value_box("Categories tested",   textOutput(ns("n_cat")),      theme = "info")
    ),
    bslib::card(
      bslib::card_header(textOutput(ns("scatter_title"))),
      plotOutput(ns("scatter"), height = "360px")
    ),
    bslib::card(
      bslib::card_header("Per-category coupling (Spearman rho of inflow vs KM median)"),
      DT::DTOutput(ns("table"))
    )
  )
}

mod_coupling_server <- function(id) {
  moduleServer(id, function(input, output, session) {

    output$pooled_rho <- renderText({
      if (is.null(demand_coupling_overall)) return("n/a")
      sprintf("%+.2f (p=%.0e)", demand_coupling_overall$spearman_rho[1],
              demand_coupling_overall$spearman_p[1])
    })
    output$pct_pos <- renderText({
      if (is.null(demand_coupling_overall)) return("n/a")
      sprintf("%.0f%%", 100 * demand_coupling_overall$pct_positive[1])
    })
    output$n_cat <- renderText({
      if (is.null(demand_coupling_overall)) return("n/a")
      format(demand_coupling_overall$n_categories[1], big.mark = ",")
    })

    cat_row <- reactive({
      req(!is.null(demand_coupling), input$category)
      dplyr::filter(demand_coupling, service_name == input$category)
    })

    output$scatter_title <- renderText({
      r <- cat_row()
      if (nrow(r) == 0) return(input$category)
      sprintf("%s — rho = %+.2f (p = %.3g), %d months",
              input$category, r$rho[1], r$p_value[1], r$n_months[1])
    })

    output$scatter <- renderPlot({
      req(!is.null(demand_coupling_monthly), input$category)
      d <- dplyr::filter(demand_coupling_monthly,
                         service_name == input$category, !is.na(km_median_days))
      validate(need(nrow(d) >= 3, "Not enough months for this category."))
      op <- par(mar = c(4, 4, 1, 1)); on.exit(par(op))
      plot(d$inflow, d$km_median_days, pch = 19, col = "#4fc3f7",
           xlab = "Monthly request inflow", ylab = "Cohort KM median (days)",
           panel.first = grid())
      if (stats::sd(d$inflow) > 0)
        abline(stats::lm(km_median_days ~ inflow, data = d),
               col = "#ff7043", lwd = 2, lty = 2)
    })

    output$table <- DT::renderDT({
      validate(need(!is.null(demand_coupling), "Run R/08_demand_coupling.R."))
      d <- demand_coupling |>
        dplyr::transmute(
          Category = service_name, Months = n_months,
          `Median inflow` = round(median_inflow, 0),
          `Median KM (d)` = round(median_km, 0),
          `Spearman rho`  = round(rho, 2),
          `p` = signif(p_value, 2))
      DT::datatable(d, rownames = FALSE, style = "bootstrap5",
                    options = list(pageLength = 12, order = list(list(4, "desc"))))
    })
  })
}
