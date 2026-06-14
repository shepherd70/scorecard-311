# =============================================================================
# PROJECT : scorecard-311  |  MODULE: citywide ranking (tracker task 16)
# Ranks communities within one service category by KM median resolution time,
# with a min_n filter. Shows the citywide baseline, a sortable table, and a
# caterpillar plot of the slowest communities with 95% CIs.
# =============================================================================

mod_citywide_ranking_ui <- function(id) {
  ns <- NS(id)
  bslib::layout_sidebar(
    sidebar = bslib::sidebar(
      title = "Filters",
      selectInput(ns("category"), "Service category", choices = CATEGORIES,
                  selected = "Roads - Signs - Missing - Damaged"),
      sliderInput(ns("min_n"), "Minimum requests per community (n ≥)",
                  min = 30, max = 200, value = 30, step = 10),
      helpText("Cells are scored only at n ≥ 30 (build floor). Ranking is on",
               "the Kaplan–Meier median; lower = faster.")
    ),
    bslib::layout_columns(
      fill = FALSE,
      bslib::value_box("Citywide KM median", textOutput(ns("cw_median")),
                       theme = "primary"),
      bslib::value_box("Communities scored", textOutput(ns("n_comm")),
                       theme = "secondary"),
      bslib::value_box("Distinguishable from citywide", textOutput(ns("n_distinct")),
                       theme = "info")
    ),
    bslib::card(
      bslib::card_header("Slowest communities (KM median ± 95% CI vs citywide)"),
      plotOutput(ns("caterpillar"), height = "460px")
    ),
    bslib::card(
      bslib::card_header("All scored communities"),
      DT::DTOutput(ns("table"))
    )
  )
}

mod_citywide_ranking_server <- function(id) {
  moduleServer(id, function(input, output, session) {

    cw_row <- reactive(dplyr::filter(citywide, service_name == input$category))

    ranked <- reactive({
      scorecard |>
        dplyr::filter(service_name == input$category,
                      !is.na(km_median_days), n >= input$min_n) |>
        dplyr::arrange(dplyr::desc(km_median_days))
    })

    output$cw_median <- renderText({
      v <- cw_row()$km_median_days
      if (length(v) == 0 || is.na(v)) "n/a" else sprintf("%.0f days", v)
    })
    output$n_comm <- renderText(format(nrow(ranked()), big.mark = ","))
    output$n_distinct <- renderText(
      sum(ranked()$distinguishable_from_citywide %in% TRUE))

    output$caterpillar <- renderPlot({
      d <- ranked()
      validate(need(nrow(d) > 0, "No communities meet the filter."))
      d <- utils::head(d, 20)
      d <- d[order(d$km_median_days), ]
      n <- nrow(d)
      cwm <- cw_row()$km_median_days
      xlim <- range(c(d$km_lcl, d$km_ucl, d$km_median_days, cwm), na.rm = TRUE)
      op <- par(mar = c(4, 12, 1, 1)); on.exit(par(op))
      plot(d$km_median_days, seq_len(n), xlim = xlim, yaxt = "n", pch = 19,
           col = "#4fc3f7", xlab = "KM median resolution (days)", ylab = "",
           panel.first = grid(ny = NA))
      segments(d$km_lcl, seq_len(n), d$km_ucl, seq_len(n), col = "#4fc3f7", lwd = 2)
      points(d$km_median_days, seq_len(n), pch = 19, col = "#4fc3f7")
      axis(2, at = seq_len(n), labels = d$comm_name, las = 1, cex.axis = 0.8)
      if (length(cwm) == 1 && !is.na(cwm)) {
        abline(v = cwm, col = "#ff7043", lwd = 2, lty = 2)
        mtext(sprintf("citywide %.0f", cwm), side = 3, at = cwm,
              col = "#ff7043", cex = 0.85)
      }
    })

    output$table <- DT::renderDT({
      d <- ranked() |>
        dplyr::transmute(
          Community = comm_name, n,
          `% open` = round(100 * pct_open, 1),
          `Naive median (d)` = round(median_closed, 0),
          `KM median (d)` = round(km_median_days, 0),
          `KM 95% CI` = sprintf("%.0f–%.0f", km_lcl, km_ucl),
          `Backlog gap (d)` = round(backlog_gap, 0),
          `Pctile in cat.` = round(km_pctile, 2),
          `Distinct.` = distinguishable_from_citywide)
      DT::datatable(d, rownames = FALSE, style = "bootstrap5",
                    options = list(pageLength = 15, order = list(list(4, "desc"))))
    })
  })
}
