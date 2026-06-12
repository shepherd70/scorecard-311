# scorecard-311

Scorecard and analysis of 311 service-request performance, built with R and Quarto.

## Overview

This project ingests 311 service-request data, computes performance metrics (volume, response time, closure rate, SLA compliance), and renders a reproducible scorecard report.

## Project structure

```
scorecard-311/
├── R/                  # Analysis and helper functions
├── data/
│   ├── raw/            # Source data (never edited by hand)
│   └── processed/      # Cleaned/derived datasets
├── reports/            # Quarto (.qmd) reports
├── output/             # Rendered figures and exports
└── scorecard-311.Rproj # RStudio project file
```

## Getting started

1. Open `scorecard-311.Rproj` in RStudio (or Positron).
2. Restore dependencies (once `renv` is initialized): `renv::restore()`
3. Place source data in `data/raw/`.
4. Render reports: `quarto render reports/`

## Requirements

- R >= 4.3
- Quarto >= 1.4

## Conventions

- Raw data in `data/raw/` is read-only; all transformations are scripted.
- Each work session happens on its own branch, merged back via PR.

## License

Private — all rights reserved.
