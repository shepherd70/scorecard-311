# Postmortem: the daily refresh never worked — and the site served June data for two months

**Date:** 2026-08-23 · **Author:** session/2026-08-23-refresh-rescue
**Impact:** https://calgary311.krevian.com served the 2026-06-27 build (data through
~2026-06-27) until 2026-08-23. The local DB kept ingesting nightly until 2026-08-01,
then stopped entirely. No metrics, trends, equity, backlog, spatial, or shinylive
rebuild ran on any scheduled run, ever.

## Timeline

| When | What |
|---|---|
| 2026-06-20 | Task 6: `deploy/refresh.ps1` + Windows Scheduled Task registered (daily 03:00). The only two runs ever to log "complete OK" happen today — one real (pre-shinylive, 9 steps), one `-DryRun`. |
| 2026-06-21 → 08-01 | Every scheduled run dies silently after logging `STEP R/02_ingest_requests.R` (see Root cause). The orphaned step-02 Rscript survives and finishes, so `yyc311.sqlite` advances nightly — masking the failure. Downstream steps and the deploy never run. |
| 2026-06-27 | Task 29 ships shinylive/Cloudflare. The refresh chain is verified **with `-DryRun` only** (`refresh-20260627-111407.log`), which skips every R step — so the bug is never exercised during verification. The site deployed manually today is the one still live on 2026-08-23. |
| 2026-08-13 | Repo migrates to WSL (`~/dev/scorecard-311`). The scheduled task keeps pointing at the now-frozen `C:\dev` copy. |
| 2026-08-15 | Last task firing (catch-up on wake, 06:18); killed mid-run (0xC000013A). Around this time the task's trigger ends up at **every 14 days** (next: 2026-08-29). |
| 2026-08-23 | Diagnosed; refresh ported to WSL (`deploy/refresh.sh`), data caught up, site redeployed, task re-registered via `wsl.exe`. |

## Root cause

Windows PowerShell 5.1 + `$ErrorActionPreference = "Stop"` + `& $rscript $s *>> $log`:
when a native command's stderr is redirected, each stderr line becomes an
`ErrorRecord`, and with EAP=Stop the **first one is a terminating error**. Rscript
always writes to stderr within seconds (renv's activation banner), so `refresh.ps1`
died right there — before appending any R output, before the `FAILED` branch,
and with **exit 0** to Task Scheduler. Reproduced 2026-08-23 with a 6-line script:
`cmd /c "echo x 1>&2"` under `*>>` kills the script identically.

The already-spawned Rscript child was not killed, so step 02 completed as an
orphan every night. That is the pernicious part: the freshest artifact anyone
would spot-check (the DB mtime) looked healthy.

## Why it wasn't caught for two months

1. **Verification used `-DryRun`**, which skips the exact code path that was broken.
2. **The failure was silent three ways**: no `FAILED` log line, exit 0 to Task
   Scheduler, and a DB that *did* refresh.
3. **Nobody consumed the dashboard's data currency** — the "last updated" evidence
   was one click away but not part of any routine.

## Fixes (this session)

- `deploy/refresh.sh` (WSL port): `set -euo pipefail`, per-step tee'd UTF-8 logs,
  an EXIT trap that logs `FAILED at <step> (exit N)` on **any** exit path, and
  "complete OK" only after the Cloudflare publish. Failure path tested with a
  failing-Rscript stub, not just a dry run.
- `deploy/register_refresh_task.ps1` now registers the task as
  `wsl.exe -d Ubuntu -e .../deploy/refresh.sh` (same pattern as the proven
  "WSL dev Backup" task); the old task definition is replaced/removed.
- `deploy/refresh.ps1` retired (deleted; recoverable from git history).

## Lessons

1. **Never verify an orchestration with a mode that skips the orchestrated steps.**
   A dry run validates sequencing, not execution. The first *real* end-to-end run
   must be watched to completion once.
2. **A pipeline that can exit without writing a failure marker will eventually do
   exactly that.** Loud failure is a property to test, not assume — inject a
   failing step and check the log.
3. **Check the artifact users see, not the intermediate that's easiest to reach.**
   The DB mtime said "healthy"; the site etag said "frozen since June".
4. `*>>` + `$ErrorActionPreference = "Stop"` + native commands is a known
   Windows PowerShell 5.1 footgun. Prefer bash for cross-platform-scheduled work,
   or `2>&1 | Out-File` with EAP left at Continue around native calls.
