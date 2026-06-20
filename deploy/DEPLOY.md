# Deploying the dashboard to shinyapps.io

The Shiny dashboard (`shiny/`) is published to [shinyapps.io](https://www.shinyapps.io)
(tracker task 22). The full SQLite store is ~1.9 GB and cannot be bundled, so the
app ships a **slim deploy DB** holding the precomputed tables plus only the raw
request rows behind the scored cells a user can drill into (~188 MB, ~1.06M rows).

## One-time setup

1. Create a free account at https://www.shinyapps.io.
2. Account → **Tokens** → *Show* → copy the `setAccountInfo()` call and run it once
   in R (from the project so `renv` is active):

   ```r
   rsconnect::setAccountInfo(name = "<your-account>",
                             token = "<token>", secret = "<secret>")
   ```

   The token is a credential — do **not** commit it; `setAccountInfo` stores it in
   your user config, outside the repo.

## Each deploy

From the project root, with the pipeline already run (`R/03`–`R/06`):

```sh
Rscript deploy/build_deploy_db.R   # rebuild data/processed/yyc311_deploy.sqlite
Rscript deploy/deploy.R            # bundle + push to shinyapps.io
```

`deploy.R` uploads an explicit allow-list only (`app.R`, the `config/` vocab +
`R/fn/fn_metrics.R` the app sources, `shiny/`, and the slim DB) — never the full
store, `renv/`, `docs/`, or `tests/`. The app appears at
`https://<your-account>.shinyapps.io/calgary-311-scorecard/`.

## How the bundle stays self-contained

- `app.R` (project root) is the entrypoint; it sets `options(scorecard311.root =
  getwd())` so `shiny/global.R` finds the sibling `config/` and `R/fn/` files
  without depending on `here::here()` resolving on the server.
- `global.R` prefers `data/processed/yyc311_deploy.sqlite` when present and reads
  the censoring snapshot from the DB's `meta` table, so deployed KM curves censor
  at exactly the same instant as the scorecard build.

## Notes / limits

- The slim DB is a build artifact (gitignored); rebuild it whenever the data
  refreshes, then redeploy.
- shinyapps.io free tier: 5 apps, limited active hours and 1 GB RAM. The app
  queries the DB on disk (not loaded into RAM), so the 188 MB DB is fine; only
  the small precomputed tables are held in memory.
- To shrink the bundle further, the slim `requests` table could be replaced with
  a precomputed per-cell `(t_days, event)` table; not needed at the current size.
- Attribution (Open Government Licence – City of Calgary) is shown in the app
  footer and is required on anything published.
