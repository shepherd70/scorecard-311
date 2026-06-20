# =============================================================================
# PROJECT : scorecard-311  |  MODULE: responsiveness over time (tracker task 23)
# Per-category KM resolution-time trend by request-year cohort: direction value
# boxes, a cohort line with 95% CI band, the citywide overall series, and a
# sortable all-category direction table. Reads precomputed temporal_* tables.
# =============================================================================

mod_trends_ui <- function(id) {
  ns <- NS(id)
  cats <- if (!is.null(temporal_trends)) sort(unique(temporal_trends$service_name)) else character(0)
  sel  <- if ("Roads - Signs - Missing - Damaged" %in% cats)
            "Roads - Signs - Missing - Damaged" else if (length(cats)) cats[1] else NULL
  bslib::layout_sidebar(
    sidebar = bslib::sidebar(
      title = "Category",
      selectInput(ns("category"), "Service category", choices = cats, selected = sel),
      helpText("KM median resolution by request-year cohort, censored at the",
               "snapshot. Recent cohorts read NA where too few have closed yet.")
    ),
    bslib::layout_columns(
      fill = FALSE,
      bslib::value_box("Trend direction", textOutput(ns("direction")), theme = "primary"),
      bslib::value_box("Slope (days/yr)", textOutput(ns("slope")),     theme = "secondary"),
      bslib::value_box("First → last KM", textOutput(ns("delta")),     theme = "info")
    ),
    bslib::card(
      bslib::card_header(textOutput(ns("cat_title"))),
      plotOutput(ns("cat_plot"), height = "360px")
    ),
    bslib::layout_columns(
      bslib::card(
        bslib::card_header("Citywide overall trend (pooled vs mix-robust, days)"),
        plotOutput(ns("overall_plot"), height = "300px")
      ),
      bslib::card(
        bslib::card_header("Trend direction — all categories"),
        DT::DTOutput(ns("summary_table"))
      )
    )
  )
}

mod_trends_server <- function(id) {
  moduleServer(id, function(input, output, session) {

    cat_rows <- reactive({
      req(!is.null(temporal_trends), input$category)
      temporal_trends |>
        dplyr::filter(service_name == input$category) |>
        dplyr::arrange(cohort_year)
    })
    summ_row <- reactive({
      if (is.null(temporal_trend_summary)) return(NULL)
      r <- dplyr::filter(temporal_trend_summary, service_name == input$category)
      if (nrow(r) == 0) NULL else r
    })

    output$direction <- renderText({ s <- summ_row(); if (is.null(s)) "n/a (too few years)" else s$direction })
    output$slope     <- renderText({ s <- summ_row(); if (is.null(s)) "n/a" else sprintf("%+.1f", s$slope_days_per_yr) })
    output$delta     <- renderText({ s <- summ_row(); if (is.null(s)) "n/a" else sprintf("%.0f → %.0f d", s$km_first, s$km_last) })

    output$cat_title <- renderText(sprintf("%s — KM median by request-year cohort", input$category))

    output$cat_plot <- renderPlot({
      d <- cat_rows()
      dk <- d[!is.na(d$km_median_days), ]
      validate(need(nrow(dk) > 0, "No estimable KM median for any cohort."))
      yr   <- dk$cohort_year
      ylim <- range(c(dk$km_lcl, dk$km_ucl, dk$km_median_days, dk$naive_median), na.rm = TRUE)
      op <- par(mar = c(4, 4, 1, 1)); on.exit(par(op))
      plot(yr, dk$km_median_days, type = "n", ylim = ylim,
           xlab = "Request-year cohort", ylab = "Resolution (days)", panel.first = grid())
      ok <- !is.na(dk$km_lcl) & !is.na(dk$km_ucl)
      if (sum(ok) >= 2) polygon(c(yr[ok], rev(yr[ok])), c(dk$km_lcl[ok], rev(dk$km_ucl[ok])),
                                col = adjustcolor("#4fc3f7", 0.2), border = NA)
      lines(yr, dk$naive_median,   col = "#ff7043", lwd = 2, lty = 2)
      lines(yr, dk$km_median_days, col = "#4fc3f7", lwd = 2)
      points(yr, dk$km_median_days, pch = 19, col = "#4fc3f7")
      legend("topleft", bty = "n", lwd = 2, lty = c(1, 2),
             col = c("#4fc3f7", "#ff7043"), legend = c("KM median (95% CI)", "naive median"))
    })

    output$overall_plot <- renderPlot({
      validate(need(!is.null(temporal_overall), "Overall trend unavailable."))
      d <- temporal_overall[order(temporal_overall$cohort_year), ]
      ylim <- range(c(d$pooled_km, d$median_category_km), na.rm = TRUE)
      op <- par(mar = c(4, 4, 1, 1)); on.exit(par(op))
      plot(d$cohort_year, d$pooled_km, type = "o", pch = 19, col = "#4fc3f7", lwd = 2,
           ylim = ylim, xlab = "Request-year cohort", ylab = "KM median (days)", panel.first = grid())
      lines(d$cohort_year, d$median_category_km, type = "o", pch = 17, col = "#ffca28", lwd = 2)
      legend("topleft", bty = "n", lwd = 2, pch = c(19, 17), col = c("#4fc3f7", "#ffca28"),
             legend = c("pooled (all requests)", "mix-robust (median of categories)"))
    })

    output$summary_table <- DT::renderDT({
      validate(need(!is.null(temporal_trend_summary), "Run R/07_trends.R."))
      d <- temporal_trend_summary |>
        dplyr::transmute(
          Category = service_name, Direction = direction,
          `Slope (d/yr)` = round(slope_days_per_yr, 1),
          `First yr` = first_year, `Last yr` = last_year,
          `KM first (d)` = round(km_first, 0), `KM last (d)` = round(km_last, 0),
          `Delta (d)` = round(delta_days, 0), `Mean n` = round(mean_n, 0))
      DT::datatable(d, rownames = FALSE, style = "bootstrap5",
                    options = list(pageLength = 12, order = list(list(2, "desc"))))
    })
  })
}
