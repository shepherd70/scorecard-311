# Calgary 311 Responsiveness — The Case Files (2026-06-14)

*A data story from the scorecard-311 project. Source: City of Calgary 311
Service Requests (`iahh-g8bj`), analysis frame 2023-01-01 → 2026-06-11
(1,762,392 requests). Resolution time is measured with a Kaplan–Meier median
that treats still-open requests as right-censored — the honest number where
backlogs exist — and reported beside the naive "median of closed requests."
All comparisons are **within request type**; non-responsiveness request types
(inquiries, feedback, applications, capital works) are excluded, and winter-only
services (snow/ice) are scored on their active season. See README for method.*

Three questions opened this investigation: **which communities get faster
service, for which request types, and is the gap systematic?** Below are the
case files. Each carries a verdict:

- **OPEN** — a real, unresolved problem the data can substantiate.
- **CLOSED** — the system is working as it should; no action implied.
- **INCONCLUSIVE** — the data cannot settle it; treat as a lead, not a finding.

---

## Case File #1 — The Sign Backlog · VERDICT: **OPEN**

**The single largest genuine-service backlog in Calgary 311 is road signage.**

`Roads - Signs - Missing - Damaged` is a high-volume responsiveness category —
**20,859 requests** in the frame — and it does not clear quickly. The naive
median already reads **142 days**; correcting for the **20% of requests still
open**, the Kaplan–Meier median rises to **197 days (~6.5 months)**. This is not
a small-sample artifact: it is one of the highest-volume categories in the
entire dataset.

The backlog is worse in specific communities. Missing/damaged sign requests run
to a KM median of **236 days in Downtown East Village**, **230 in McKenzie
Lake**, and **203 in Canyon Meadows** — each with ~1 in 5 requests still open.

A second signage category sharpens the geographic story. `Roads - Signs -
Traffic and Pedestrian` clears in a **citywide median of just 7 days** — but in
fast-growing suburban communities it does not:

| Community | KM median (days) | Citywide | Slower by | n |
|---|--:|--:|--:|--:|
| Skyview Ranch | 266 | 7 | **259** | 61 |
| Aspen Woods | 214 | 7 | 207 | 114 |
| Douglasdale/Glen | 180 | 7 | 173 | 85 |
| Cranston | 172 | 7 | 165 | 141 |
| Evanston | 160 | 7 | 153 | 117 |

Every row above is **statistically distinguishable** from the citywide median
(its 95% KM confidence interval excludes 7 days) — these are real disparities,
not noise. The pattern is striking: newer **growth communities** wait *tens of
times longer* for traffic-sign work, plausibly because signage there is
entangled with active subdivision build-out rather than routine maintenance.

**Verdict — OPEN.** Road signage is where the responsiveness system is most
backed up, both citywide (missing/damaged signs, ~6.5 months) and
geographically (traffic signs in growth communities). Worth operational follow-up.

---

## Case File #2 — The Censoring Trap · VERDICT: **OPEN**

**Some of the worst backlogs are invisible to the City's own headline numbers.**

`Roads - Sidewalk - Curb and Gutter Repair` looks like a fast service: the naive
median is **4 days**. But **25% of its 18,153 requests are still open**, so that
4-day figure only describes the requests lucky enough to have closed. Look at
the communities where the open share is highest and the picture inverts:

| Community | naive median | KM median | % open | n |
|---|--:|--:|--:|--:|
| Panorama Hills | 6 d | **197 d** | 47% | 137 |
| Elbow Park | 30 d | **197 d** | 42% | 152 |

Elbow Park's curb-and-gutter requests run **185 days slower than citywide** and
the gap is statistically distinguishable. A resident reading "median 4 days"
would have no idea that nearly half of these requests in their community are
sitting open past six months.

The most extreme single cell in the entire scorecard is `Roads - Backlane
Maintenance` in **Greenview**: naive median **35 days**, KM median **269 days** —
a **234-day backlog gap**, and **264 days slower than the citywide median** for
that category (distinguishable). The naive number understates the true wait by a
factor of roughly eight.

**Verdict — OPEN.** Wherever a category combines a low naive median with a high
open share, the headline number is hiding a backlog. Curb-and-gutter and
backlane maintenance are the clearest offenders. This is exactly the failure
mode the Kaplan–Meier method was adopted to catch.

---

## Case File #3 — The Equity Question · VERDICT: **INCONCLUSIVE**

**Is slower service systematically aimed at less-advantaged communities? On the
evidence here — no.**

Each community's within-category responsiveness rank was tested against the
City's official **Calgary Equity Index** (5-domain weighted score). If
disadvantaged communities were systematically slower, lower equity scores would
track with worse (higher) percentile ranks. They do not:

- **Pooled association: Spearman ρ = 0.003 (p = 0.82); linear slope ≈ 0
  (p = 0.61).** Effectively zero.
- **Per category:** the 109 categories split **52% negative / 48% positive**
  around a median ρ of −0.009 — scatter around zero, not a consistent tilt.

Within request type, **lower-equity communities are not systematically slower.**
That is a genuinely reassuring result for service equity — but it is filed
**INCONCLUSIVE**, not CLOSED, because of two real limits: the equity index is
**2021** while responsiveness is **2023→**, and **136 of 319 communities** (the
new-growth and industrial areas, with no 2021 equity score) drop out of the test.

**One lead remains OPEN.** Of all categories, `GFL - Black Cart Collection`
shows the strongest disadvantage-tracks-slowness signal (**ρ = −0.53** across 36
communities): lower-equity communities wait reliably longer for black-cart
(garbage) collection. With 109 categories tested, one strong correlation can
arise by chance — but given the basic-service nature of garbage collection, this
one is worth a targeted look rather than dismissal.

---

## Sidebar — What's Working · VERDICT: **CLOSED**

Lest the case files read as an indictment: Calgary's high-volume core services
are fast and clear cleanly. `Roads - Pothole Maintenance`, `WRS - Waste -
Residential`, `WRS - Recycling - Blue Cart`, `WRS - Compost - Green Cart`, and
`Roads - Snow and Ice Control` each post a **~1-day median with under 5% of
requests open**. Where the work is routine and resourced, the system performs
well — which is what makes the backlogged categories above stand out.

---

## Extended case files (2026-06-20) — time, load, space, live backlog

*Cases #1–3 are cross-sectional (one median per cell over 2023→). Four new layers
(run-order steps 7–10) add the dimensions a single snapshot can't show.
Reproduce from `output/temporal_*.csv`, `output/demand_coupling_*.csv`,
`output/backlog_*.csv`, `output/spatial_*.csv`.*

## Case File #4 — The Sign Backlog Is Getting Worse · VERDICT: **OPEN**

Case #1 found the sign backlog; the trend layer shows it is **widening, not
holding**. Tracking `Roads - Signs - Missing - Damaged` by request-year cohort
(Kaplan–Meier median, censored at the snapshot), the cohort median climbed from
**~8 days in 2016 to ~156 days in 2025** — a Theil–Sen slope of **+18 days per
year**, the steepest deterioration of any responsiveness category. The Case #1
backlog is not a stable equilibrium; it has compounded for most of a decade.

The same layer files the counter-evidence fairly. Of 220 trend-summarised
categories, **37 are improving** outright — most strikingly `Roads - Pothole
Maintenance` (~36 → ~1 day) and `Roads - Signs - Traffic and Roadmarking`
(~199 → ~7). The City demonstrably *can* drive a category's resolution time down;
missing/damaged signs is going the other way.

**Verdict — OPEN, and trending the wrong way.** Pair with Case #1.

## Case File #5 — Does the City Slow Down When Busy? · VERDICT: **OPEN (modest)**

A queueing question no volume dashboard asks: within a category, do months of
heavier request inflow resolve slower? Across 106 categories with enough monthly
history, the pooled within-category association is **Spearman ρ ≈ +0.10
(p ≈ 2×10⁻⁹)**, and **66% of categories are positive**. The effect is small but
real and systematic — and concentrates exactly where queueing predicts:
weather-driven surge services. `WATS - Catch Basin Concerns` (ρ 0.78),
`WATS - Service and Main Valve Issues` (0.73), and `Bylaw - Snow and Ice on
Sidewalk` (0.73) all slow markedly in their busy months.

**Verdict — OPEN (modest).** The City slows a little under load, mostly in
storm-driven categories. Filed as an association, not causation: a backlogged
category's recent months carry more censoring, which can mask or invert the
signal (the heavily-open sign backlog reads negative here). Read per-category.

## Case File #6 — The Standing Backlog · VERDICT: **OPEN**

The scorecard measures how fast requests *close*; this asks what is **open right
now**. As of the 2026-06-11 snapshot, **68,182 responsiveness requests are open,
median age 697 days — and 47.7% have been open more than two years.** The oldest
single open request dates to August 2017 (~8.8 years). The largest aging
backlogs corroborate the earlier cases: curb-and-gutter repair (5,440 open,
median 582 d), backlane maintenance (3,528 / 644 d), and missing/damaged signs
(4,195 / 175 d).

This view also caught a **data-quality flag**: `311 Contact Us` accounts for
**26,490 open requests (~39% of the entire backlog), 98% over a year old** — it
behaves like a contact log that never formally closes, not a field response. It
passes the conservative name-based classifier as `responsiveness` and should be
reviewed for the task-9 exclusion policy; excluding it would cut the "median 697
days" figure substantially.

**Verdict — OPEN.** A large, genuinely old standing backlog exists; quantify it
net of the `311 Contact Us` artifact before headlining a single number.

## Case File #7 — Slowness Clusters — But Not Where Equity Predicts · VERDICT: **RESOLVED (reframes Case #3)**

Case #3 found **no** association between slowness and the equity index and left
the equity question INCONCLUSIVE. The spatial layer explains why. Testing the
within-category slowness rank for geographic clustering returns a **global
Moran's I of 0.144 (z = 4.3, p ≈ 2×10⁻⁵)**: slow communities **do** sit next to
other slow communities — and 48 of 78 categories cluster significantly. The
variation is not random.

But the cluster is in an unexpected place. The Getis–Ord Gi\* **hot (slow)**
spots are **affluent inner-city communities along the Elbow River** — Roxboro,
Rideau Park, Erlton, **Elbow Park (the city's *highest*-equity community)**,
Cliff Bungalow, Mission. The **cold (fast)** spots are southwest (Oakridge, Pump
Hill, Bayview). Slowness is strongly **geographic**, but that geography runs
*orthogonal to* — if anything mildly opposite — the equity index.

**Verdict — RESOLVED.** This closes the loop on Case #3: there is no equity gap
**because** the geography of slow service is **operational, not socioeconomic** —
older, established inner-city neighbourhoods (mature trees, aging infrastructure,
on-street complexity) generate slower-clearing work regardless of affluence. The
equity question is answered; the remaining question is operational.

---

## Methods & honest limits

- **Right-censoring.** KM median treats open requests as censored at the data
  snapshot; the naive median (closed requests only) is biased optimistic
  wherever backlogs exist. Divergence between them (`backlog_gap`) is the signal.
- **Within-category only.** A pothole and a tax inquiry carry different implicit
  SLAs; all ranks are within `service_name`.
- **Scope.** Non-responsiveness request types are excluded (inquiries, feedback,
  applications, capital works, dead stubs) — ~79% of requests retained. Cells
  under n = 30 are reported but not scored.
- **Seasonal services.** Winter-only field services (snow/ice) are scored on
  their active season (Nov–Mar), not the full year: their sparse off-season
  requests are unrepresentative and would bias the in-season number optimistic.
  Flagged data-drivenly (≥85% winter share); see `output/seasonality.csv`.
- **Uncertainty.** Distinguishable-from-citywide claims use the cell's 95% KM
  confidence interval. Per-category equity correlations are not corrected for
  multiple testing — treat individual category signals as leads.
- **Equity coverage.** 2021 index vs 2023→ responsiveness; 8,380 of 9,612 scored
  cells (182 communities) covered.
- **Trends (Case #4).** Cohort = request-year; KM median censored at the snapshot,
  so immature recent cohorts read NA, not falsely-fast. Direction is a Theil–Sen
  slope (robust to a single odd year). Spans 2016→, so pre-2021 practice differs —
  the trend *shows* that change rather than hiding it.
- **Coupling (Case #5).** Monthly inflow vs that cohort's KM median, within
  category; months <90 days before the snapshot (immature) or with <20 closures
  are dropped; pooled on within-category percentiles. Association, not causation.
- **Backlog (Case #6).** Open rows (non-terminal status) across all years, aged at
  the snapshot, responsiveness-classified only (so multi-year capital works are
  not mislabeled backlog). `311 Contact Us` is an unresolved classifier edge case.
- **Spatial (Case #7).** Community centroids = mean of request points (Calgary
  bbox, ≥30 points); k-NN (k=6) spatial weights; Moran's I and Getis–Ord Gi\* with
  normal-approximation significance. Hand-rolled in base R — no `sf`/`spdep`.

*Reproduce: core — `R/03_build_metrics.R` (scorecard), `R/04_ingest_equity.R` +
`R/05_equity_analysis.R` (equity). Extended — `R/07_trends.R`,
`R/08_demand_coupling.R`, `R/09_backlog_aging.R`, `R/10_spatial.R`. Underlying
tables in `output/scorecard_comm_x_category.csv`, `output/citywide_by_category.csv`,
`output/equity_association_by_category.csv`, `output/temporal_*.csv`,
`output/demand_coupling_*.csv`, `output/backlog_*.csv`, `output/spatial_*.csv`.*
