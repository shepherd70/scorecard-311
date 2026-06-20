# =============================================================================
# PROJECT : scorecard-311  |  MODULE: open-backlog aging (tracker task 25)
# What is open right now and how old? Headline value boxes, a bucketed age
# distribution, a per-category backlog table, and the oldest-open leaderboard.
# Reads precomputed backlog_* tables (no inputs -- this is an overview panel).
# =============================================================================

mod_backlog_ui <- function(id) {
  ns <- NS(id)
  tagList(
    bslib::layout_columns(
      fill = FALSE,
      bslib::value_box("Open requests", textOutput(ns("n_open")),     theme = "primary"),
      bslib::value_box("Median age",    textOutput(ns("median_age")), theme = "secondary"),
      bslib::value_box("Open > 2 years", textOutput(ns("over2")),     theme = "danger")
    ),
    bslib::card(
      bslib::card_header("Open-backlog age distribution"),
      plotOutput(ns("dist"), height = "300px")
    ),
    bslib::layout_columns(
      bslib::card(
        bslib::card_header("Backlogs by category (open count, age)"),
        DT::DTOutput(ns("aging"))
      ),
      bslib::card(
        bslib::card_header("Oldest individual open requests"),
        DT::DTOutput(ns("oldest"))
      )
    )
  )
}

mod_backlog_server <- function(id) {
  moduleServer(id, function(input, output, session) {

    output$n_open <- renderText({
      if (is.null(backlog_overall)) return("n/a")
      format(backlog_overall$n_open[1], big.mark = ",")
    })
    output$median_age <- renderText({
      if (is.null(backlog_overall)) return("n/a")
      paste(format(round(backlog_overall$median_age_days[1]), big.mark = ","), "days")
    })
    output$over2 <- renderText({
      if (is.null(backlog_overall)) return("n/a")
      sprintf("%.0f%%", 100 * backlog_overall$share_over_730[1])
    })

    output$dist <- renderPlot({
      validate(need(!is.null(backlog_distribution), "Run R/09_backlog_aging.R."))
      ord <- c("0-30d", "31-90d", "91-180d", "181-365d", "1-2yr", ">2yr")
      d <- backlog_distribution[match(ord, backlog_distribution$bucket), ]
      d <- d[!is.na(d$bucket), ]
      op <- par(mar = c(4, 4, 1, 1)); on.exit(par(op))
      bp <- barplot(d$n_open, names.arg = d$bucket, col = "#4fc3f7", border = NA,
                    xlab = "Age bucket", ylab = "Open requests",
                    ylim = c(0, max(d$n_open) * 1.12), panel.first = grid(nx = NA))
      text(bp, d$n_open, labels = format(d$n_open, big.mark = ","),
           pos = 3, cex = 0.85, col = "#e8ecf4", xpd = NA)
    })

    output$aging <- DT::renderDT({
      validate(need(!is.null(backlog_aging), "Run R/09_backlog_aging.R."))
      d <- backlog_aging |>
        dplyr::transmute(
          Category = service_name, Open = n_open,
          `Median age (d)` = round(median_age_days, 0),
          `p90 age (d)` = round(p90_age_days, 0),
          `> 1yr` = n_over_365,
          `% > 1yr` = round(100 * share_over_365, 0))
      DT::datatable(d, rownames = FALSE, style = "bootstrap5",
                    options = list(pageLength = 12, order = list(list(1, "desc"))))
    })

    output$oldest <- DT::renderDT({
      validate(need(!is.null(backlog_oldest), "Run R/09_backlog_aging.R."))
      d <- backlog_oldest |>
        dplyr::transmute(
          Request = request_id, Category = service_name, Community = comm_name,
          Requested = substr(requested_date, 1, 10),
          `Age (d)` = round(age_days, 0))
      DT::datatable(d, rownames = FALSE, style = "bootstrap5",
                    options = list(pageLength = 12, order = list(list(4, "desc"))))
    })
  })
}
