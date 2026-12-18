# BrassDB

Governed database access for the 'shiny' applications built by BRASS DIGITAL LAB.

BrassDB sits between 'shiny' modules and the database engines. Application code
calls `brass_*()` functions and never calls `DBI::dbConnect()` itself, so
pooling, transactions with retry, in-transaction audit, versioned migrations and
clinic scoping apply in one place, on SQLite and PostgreSQL.

Status: **phase 0 (foundations)**. The package is a skeleton; the core layer
arrives in version 0.1. See `DECISIONS.md` for the approved decisions.

## Repository layout

| Path | What it holds |
|---|---|
| `R/`, `tests/` | The package and its tests (testthat edition 3) |
| `.github/workflows/R-CMD-check.yaml` | R CMD check on Windows and Ubuntu; Ubuntu runs PostgreSQL 19 |
| `DECISIONS.md` | Decisions D1 to D4 and the standing rules |
| `inst/NOTICE` | Third-party licences of the imported packages |
| `tools/caims_sql_inventory.R` | Lists every database call in CAIMS |
| `inventory/caims_sql.csv` | The porting worklist for phases 3 and 4 (plus `_summary.txt`) |
| `bench/caims_baseline.R` | Times the CAIMS suite and ten operations on the fixture |
| `bench/baseline_sqlite.csv` | The phase 0 baseline |
| `renv.lock` | Package versions for development (`renv::restore()`) |

## Development

```r
# From the repository root, in RStudio or Positron
renv::restore()                 # optional: the pinned versions
roxygen2::roxygenise()
testthat::test_local()
rcmdcheck::rcmdcheck(args = "--no-manual")
```

PostgreSQL tests run when `BRASSDB_PG_HOST` is set (also `BRASSDB_PG_PORT`,
`BRASSDB_PG_DB`, `BRASSDB_PG_USER`, `BRASSDB_PG_PASSWORD`) and skip otherwise.

## Phase 0 tools

```r
# Both read a CAIMS working copy, never the deployed app and never config/.caims_secret
Rscript tools/caims_sql_inventory.R ../caims-frontier inventory/caims_sql.csv
Rscript bench/caims_baseline.R <caims-working-copy> bench/baseline_sqlite.csv
```

`caims_baseline.R` runs the CAIMS suite only when the copy's
`data/clinic.db` is byte-identical to `tests/fixtures/caims_test_fixture.db`;
use `--no-suite` to time the ten operations alone.

## Licence

MIT (open core, decision D2). Proprietary features go in the separate
BrassDB.enterprise package, never in this repository.
