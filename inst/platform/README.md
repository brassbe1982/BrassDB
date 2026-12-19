# {{title}}

A BRASS platform made with `BrassDB::brass_new_platform()` (BrassDB {{brassdb_version}}).

## Run it

In RStudio or Positron, open this folder and run `shiny::runApp()`. With no
settings it uses SQLite in `data/`, applies `migrations/` and stores
documents and extracts in `data/`. Start the worker in a second terminal with
`Rscript worker.R` for exports, the audit sealer and analytics refresh.

Tests: `Rscript tests/testthat.R`.

## What is already in place

| Part | Where |
|---|---|
| Pools with a separate report budget | `R/db.R` |
| Audit log with a hash chain, sealed by the worker | `migrations/0001_brass_core.R`, `worker.R` |
| Documents with an access rule, and ClamAV on the server | `R/db.R` (`platform_document_access`) |
| Jobs and exports (CSV, Excel, Parquet) | `R/mod_reports.R`, `worker.R` |
| Outbox events | `R/mod_notes.R` (`brass_emit`), `worker.R` |
| Live screens | `R/mod_notes.R` (`brass_live_query`) |
| Analytics on DuckDB | `R/db.R`, `R/mod_reports.R` |
| Clinic scoping on PostgreSQL | `migrations/0003_notes_live_and_scope.R` |
| Install pack for the server | `deploy/pack.R` |

Replace the `notes` example with the platform's tables (new migrations,
numbered after 0003) and modules. Keep `platform_user()` in `R/db.R` in step
with the platform's login.

## Ship it

`Rscript deploy/pack.R 0.1.0` writes `../{{name}}-0.1.0/`, an offline install
pack: see its `PACK.md`. Upgrades: a new pack, then `upgrade.sh`.

The pack sets `BRASSDB_CLINIC_ID` (from `PACK_CLINIC_ID`, 1 by default):
with clinic scoping, a server with no clinic refuses every write to scoped
tables. A server shared by several clinics gives each clinic's users their
clinic with `brass_with_clinic()` at login instead.
