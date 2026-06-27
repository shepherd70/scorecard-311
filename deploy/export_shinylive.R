# =============================================================================
# PROJECT      : scorecard-311
# SCRIPT       : deploy/export_shinylive.R
# AUTHOR       : Travis Shepherd
# DATE         : 2026-06-27
# DESCRIPTION  : Exports the assembled shinylive app dir to a deploy-ready static
#                site for Cloudflare Pages. Runs shinylive::export, then writes the
#                root _headers file that grants the site cross-origin isolation
#                (COOP/COEP) -- webR needs SharedArrayBuffer, so without these
#                headers the app will not boot on Pages. Last stage of the trio:
#                build_shinylive_data.R -> build_shinylive_app.R -> export_shinylive.R.
# DEPENDENCIES : shinylive (>= 0.5.0), here. Run the two builders first.
# =============================================================================

appdir <- here::here("deploy", "shinylive_build", "app")
site   <- here::here("deploy", "shinylive_build", "site")
if (!dir.exists(appdir)) stop("Assemble the app first (deploy/build_shinylive_app.R): ", appdir)
if (dir.exists(site)) unlink(site, recursive = TRUE)

shinylive::export(appdir, site)

# Cloudflare Pages applies a root _headers file to matching responses. webR's
# SharedArrayBuffer requires cross-origin isolation; these two headers are what
# made the local browser smoke test boot, and Pages needs them too.
writeLines(c(
  "/*",
  "  Cross-Origin-Opener-Policy: same-origin",
  "  Cross-Origin-Embedder-Policy: require-corp"
), file.path(site, "_headers"))

allf <- list.files(site, recursive = TRUE, full.names = TRUE)
big  <- allf[file.info(allf)$size >= 25 * 1024^2]   # Cloudflare Pages per-file limit
message(sprintf("Exported %s\n  %d files, %.1f MiB total; files >=25 MiB: %d; _headers written.",
                site, length(allf), sum(file.info(allf)$size) / 1024^2, length(big)))
if (length(big)) {
  message("WARNING: these exceed Cloudflare's 25 MiB/file limit:\n  ",
          paste(basename(big), collapse = ", "))
}
