# =============================================================================
# PROJECT : scorecard-311  |  MODULE: community detail (tracker task 15)
# For one community: its equity standing, a table of every scored category with
# naive vs KM medians, and an on-demand Kaplan–Meier survival curve for a chosen
# category (open requests censored at the snapshot), with the citywide median.
# =============================================================================

mod_community_detail_ui <- function(id) {
  ns <- NS(id)
  bslib::layout_sidebar(
    sidebar = bslib::sidebar(
      title = "Community",
      selectInput(ns("community"), "Community", choices = COMMUNITIES,
                  selected = "ELBOW PARK"),
      selectInput(ns("category"), "Category (for survival curve)", choices = NULL),
      helpText("KM curve = share of requests still open over days since",
               "request. Lower/faster curves drop sooner.")
    ),
    bslib::layout_columns(
      fill = FALSE,
      bslib::value_box("Equity score", textOutput(ns("equity")),
                       theme = "primary"),
      bslib::value_box("Scored categories", textOutput(ns("n_cat")),
                       theme = "secondary"),
      bslib::value_box("Requests / 1k households·yr", textOutput(ns("demand")),
                       theme = "info")
    ),
    bslib::card(
      bslib::card_header(textOutput(ns("curve_title"))),
      plotOutput(ns("km_curve"), height = "380px")
    ),
    bslib::card(
      bslib::card_header("All scored categories in this community"),
      DT::DTOutput(ns("table"))
    )
  )
}

mod_community_detail_server <- function(id) {
  moduleServer(id, function(input, output, session) {

    comm_cells <- reactive({
      scorecard |>
        dplyr::filter(comm_name == input$community, !is.na(km_median_days)) |>
        dplyr::arrange(dplyr::desc(km_median_days))
    })

    # Category choices follow the selected community's scored categories.
    observeEvent(comm_cells(), {
      cats <- comm_cells()$service_name
      updateSelectInput(session, "category", choices = cats,
                        selected = if (length(cats)) cats[1] else NULL)
    })

    output$equity <- renderText({
      if (is.null(equity)) return("n/a")
      e <- dplyr::filter(equity, comm_name == input$community)
      if (nrow(e) == 0) "No 2021 score"
      else sprintf("%.1f%s", e$equity_score[1],
                   if (e$n_csa[1] > 1) " (avg)" else "")
    })
    output$n_cat <- renderText(format(nrow(comm_cells()), big.mark = ","))

    # Annualized 311 responsiveness requests per 1,000 households (demand
    # context, task 10). 2021 census base, so flagged low-confidence where the
    # household count is too small/stale to trust (new-growth communities).
    output$demand <- renderText({
      if (is.null(households)) return("n/a")
      h <- dplyr::filter(households, comm_name == input$community)
      if (nrow(h) == 0 || !as.logical(h$has_households[1])) return("No 2021 data")
      v <- format(round(h$req_per_1k_hh_yr[1]), big.mark = ",")
      if (!as.logical(h$reliable_base[1])) paste0(v, " (low conf.)") else v
    })

    output$curve_title <- renderText({
      req(input$category)
      row <- dplyr::filter(comm_cells(), service_name == input$category)
      if (nrow(row) == 0) return(input$category)
      sprintf("%s — KM median %.0f d (naive %.0f d), %.0f%% open, n=%d",
              input$category, row$km_median_days, row$median_closed,
              100 * row$pct_open, row$n)
    })

    output$km_curve <- renderPlot({
      req(input$community, input$category)
      st <- km_steps(input$community, input$category)
      validate(need(!is.null(st) && nrow(st) > 1,
                    "No closed requests to estimate a curve."))
      op <- par(mar = c(4, 4, 1, 1)); on.exit(par(op))
      # Step function -- precomputed at build time in the serverless bundle, else
      # a live survfit. Drawn by hand so both sources render identically: solid
      # survival step + dashed 95% CI steps (as plot.survfit would).
      plot(st$day, st$surv, type = "s", lwd = 2, col = "#4fc3f7", ylim = c(0, 1),
           xlab = "Days since request", ylab = "Share still open")
      lines(st$day, st$lower, type = "s", col = "#4fc3f7", lty = 2)
      lines(st$day, st$upper, type = "s", col = "#4fc3f7", lty = 2)
      abline(h = 0.5, col = "grey60", lty = 3)
      cwm <- dplyr::filter(citywide, service_name == input$category)$km_median_days
      if (length(cwm) == 1 && !is.na(cwm)) {
        abline(v = cwm, col = "#ff7043", lwd = 2, lty = 2)
        mtext(sprintf("citywide median %.0f d", cwm), side = 3, at = cwm,
              col = "#ff7043", cex = 0.85)
      }
    })

    output$table <- DT::renderDT({
      d <- comm_cells() |>
        dplyr::transmute(
          Category = service_name, n,
          `% open` = round(100 * pct_open, 1),
          `Naive median (d)` = round(median_closed, 0),
          `KM median (d)` = round(km_median_days, 0),
          `Backlog gap (d)` = round(backlog_gap, 0),
          `Pctile in cat.` = round(km_pctile, 2),
          `Distinct.` = distinguishable_from_citywide)
      DT::datatable(d, rownames = FALSE, style = "bootstrap5",
                    options = list(pageLength = 15, order = list(list(5, "desc"))))
    })
  })
}
