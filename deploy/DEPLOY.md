# Deploying the dashboard

The dashboard ships two ways. **Cloudflare Pages (serverless shinylive) is the
current production target** — it runs entirely in the browser via webR /
WebAssembly, so there is no server to host, no active-hours cap, and no per-app
RAM limit. The older **shinyapps.io** path (a hosted Shiny server) is kept at the
bottom for reference but is **superseded**.

---

## Cloudflare Pages — serverless shinylive (current)

Production: **https://calgary311.krevian.com** (Pages project
`calgary-311-scorecard`; fallback **https://calgary-311-scorecard.pages.dev**).

Because the app runs in webR, the whole dataset must ship as static files under
Cloudflare Pages' **25 MiB-per-file** limit. We can't bundle raw request rows, so
each scored cell's Kaplan–Meier curve is **precomputed at build time** and stored
as a compact, integer-encoded step function (~9 MiB DB). `global.R` reads the
precomputed curves when present and falls back to live `survfit` otherwise, so the
exact same app code runs in both targets.

### One-time setup

1. Install Node (for `npx`); wrangler runs via `npx wrangler` — no global install.
2. Authenticate wrangler against the Cloudflare account that owns the `krevian.com`
   zone:
   ```sh
   npx wrangler login
   ```
3. **Custom domain (one-time).** Add a DNS record in the `krevian.com` zone:

   | Type | Name | Target | Proxy |
   |---|---|---|---|
   | CNAME | `calgary311` | `calgary-311-scorecard.pages.dev` | Proxied |

   The Pages project's custom domain `calgary311.krevian.com` then validates (HTTP
   method) and SSL provisions automatically. wrangler's OAuth token has **no
   DNS-edit scope**, so create this record via the Cloudflare dashboard (or the
   `dns_records` API with a token that has DNS:Edit).

### Each deploy

Automated: the scheduled refresh (`deploy/refresh.sh`, daily via Task Scheduler →
`wsl.exe`; see README **Deployment & refresh**) runs the pipeline, rebuilds the
bundle, and publishes. Manually, from the project root with the pipeline already
run (`R/03`–`R/10`):

```sh
Rscript deploy/build_shinylive_data.R   # 1. precompute KM curves -> data/processed/yyc311_shinylive.sqlite (<25 MiB)
Rscript deploy/build_shinylive_app.R    # 2. assemble self-contained app dir -> deploy/shinylive_build/app
Rscript deploy/export_shinylive.R       # 3. shinylive::export -> deploy/shinylive_build/site (+ _headers)
npx wrangler pages deploy deploy/shinylive_build/site \
    --project-name calgary-311-scorecard --branch main
```

`--branch main` makes this a **production** deployment. Without it, wrangler infers
the current git branch and publishes a *preview* deployment instead.

### How the bundle stays self-contained / boots in webR

- **`build_shinylive_data.R`** precomputes each scored cell's KM step function
  (survival + 95% CI as per-mille integers, one row per integer day) at the fixed
  build snapshot, so a browser draw is identical to a server `survfit` —
  compute-once, not compute-per-click. It slims `scorecard` to scored rows, copies
  the small precomputed tables, writes `cell_curves` + `cell_index` + `meta`, and
  VACUUMs.
- **`build_shinylive_app.R`** copies the exact runtime closure (`config/`,
  `R/fn/fn_metrics.R`, `shiny/`) plus the slim DB into one tree in the **same
  repo-relative layout**, and writes an `app.R` that sets `scorecard311.root` and
  `scorecard311.db` to the app dir — so `shiny/global.R` and the modules run
  **unchanged** (no forked copy to drift).
- **`export_shinylive.R`** runs `shinylive::export`, then writes the root
  `_headers` file granting **cross-origin isolation** (`Cross-Origin-Opener-Policy:
  same-origin` + `Cross-Origin-Embedder-Policy: require-corp`). webR needs
  `SharedArrayBuffer`, which requires isolation — **without `_headers` the app will
  not boot on Pages.** Cloudflare Pages applies a root `_headers` file to matching
  responses automatically (verify with `curl -I` after deploy).

### Notes / limits

- The slim DB and `deploy/shinylive_build/` are build artifacts (gitignored);
  rebuild + redeploy whenever the data refreshes.
- Every exported file must stay < 25 MiB; the data builder warns at 24 MiB and the
  exporter warns if any exported file crosses the limit.
- `shinylive` is pinned in `renv.lock` (0.5.0); reproduce the site with the pinned
  version.
- First load downloads the webR runtime + R packages into the browser, so initial
  boot takes ~20–60 s (cached thereafter). The honeycomb spinner is normal.
- Attribution (Open Government Licence – City of Calgary) is shown in the app
  footer and is required on anything published.

---

## shinyapps.io — hosted Shiny server (legacy, superseded)

The Shiny dashboard (`shiny/`) was previously published to
[shinyapps.io](https://www.shinyapps.io) (tracker task 22). The full SQLite store
is ~1.9 GB and cannot be bundled, so that path ships a **slim deploy DB** holding
the precomputed tables plus only the raw request rows behind the scored cells a
user can drill into (~188 MB, ~1.06M rows). This path still works but is no longer
the production target.

### One-time setup

1. Create a free account at https://www.shinyapps.io.
2. Account → **Tokens** → *Show* → copy the `setAccountInfo()` call and run it once
   in R (from the project so `renv` is active):

   ```r
   rsconnect::setAccountInfo(name = "<your-account>",
                             token = "<token>", secret = "<secret>")
   ```

   The token is a credential — do **not** commit it; `setAccountInfo` stores it in
   your user config, outside the repo.

### Each deploy

From the project root, with the pipeline already run (`R/03`–`R/06`):

```sh
Rscript deploy/build_deploy_db.R   # rebuild data/processed/yyc311_deploy.sqlite
Rscript deploy/deploy.R            # bundle + push to shinyapps.io
```

`deploy.R` uploads an explicit allow-list only (`app.R`, the `config/` vocab +
`R/fn/fn_metrics.R` the app sources, `shiny/`, and the slim DB) — never the full
store, `renv/`, `docs/`, or `tests/`. The app appears at
`https://<your-account>.shinyapps.io/calgary-311-scorecard/`.

### How the bundle stays self-contained

- `app.R` (project root) is the entrypoint; it sets `options(scorecard311.root =
  getwd())` so `shiny/global.R` finds the sibling `config/` and `R/fn/` files
  without depending on `here::here()` resolving on the server.
- `global.R` prefers `data/processed/yyc311_deploy.sqlite` when present and reads
  the censoring snapshot from the DB's `meta` table, so deployed KM curves censor
  at exactly the same instant as the scorecard build.
