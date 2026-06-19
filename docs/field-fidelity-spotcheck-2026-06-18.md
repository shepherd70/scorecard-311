# 311 ingest field-fidelity spot-check (2026-06-18)

**Tracker task 5.** Verdict: **PASS**

- Sample: 20 stored requests, seeded (`set.seed(311)`) random draw over the full store.
- Portal: dataset `iahh-g8bj` on `data.calgary.ca`, re-queried by `service_request_id`.
- Store captured 2026-06-14; checked 2026-06-18, so legitimate drift is bounded to mutable fields.
- Comparisons: 220 (id x field). Immutable mismatches: **0**. Genuine mutable mismatches: **0**. Expected drift: 0.
- Portal returned 20 of 20 sampled ids.

## Method

Each sampled record's live portal row is run through the **same** `map_columns()`
transform used at ingest, then compared field-by-field to the stored row. Immutable
fields (`requested_date`, `service_name`, `comm_code`/`comm_name`, `source`,
`longitude`, `latitude`) must match exactly. Mutable fields (`status`, `closed_date`,
`updated_date`) are allowed to differ only as **DRIFT** (portal in a more-advanced
state: open->closed or a later timestamp); anything else is a **MISMATCH**.

## Sampled request ids

`16-00398368`, `16-00812914`, `17-01086937`, `17-01235073`, `18-00675299`, `18-01090473`, `19-00006400`, `19-00193882`, `19-00497967`, `20-00250649`, `21-00137302`, `21-00387322`, `22-00865773`, `23-00328123`, `23-00691011`, `24-00023002`, `24-00378626`, `24-00385014`, `25-00080218`, `26-00276144`

## Expected drift (mutable fields, portal more advanced)

_(none)_

## Genuine mismatches

_(none)_

