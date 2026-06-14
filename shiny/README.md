# scorecard-311 — Shiny dashboard

Module-based Shiny app (dark `bslib` theme) over the responsiveness scorecard.
Reads the `scorecard`, `citywide`, and `equity_index` tables from
`data/processed/yyc311.sqlite`, and rebuilds Kaplan–Meier survival curves on
demand from the `requests` table (reusing `R/fn/fn_metrics.R` — no duplicated
logic). See tracker tasks 14–16.

## Run

From the project root (with `renv` active so `shiny`/`bslib`/`DT` resolve):

```r
shiny::runApp("shiny", launch.browser = TRUE)
```

or `Rscript -e "shiny::runApp('shiny', launch.browser = TRUE)"`.

Requires the pipeline to have been run first (`R/02`–`R/05`) so the SQLite
tables exist.

## Layout

```
shiny/global.R                 DB connect, load tables, KM-curve helper, sources modules
shiny/ui.R / server.R          dark navbar scaffold (task 14)
shiny/modules/
  mod_citywide_ranking.R       rank communities within a category, min_n filter (task 16)
  mod_community_detail.R       one community: category table + KM curves + equity (task 15)
```

## Panels

- **Citywide ranking** — pick a service category; rank communities by KM median
  with a min-n filter, citywide baseline, a CI caterpillar of the slowest
  communities, and a sortable table.
- **Community detail** — pick a community; see its equity score, every scored
  category (naive vs KM median, backlog gap, distinguishable-from-citywide), and
  an on-demand KM survival curve for a chosen category against the citywide median.
