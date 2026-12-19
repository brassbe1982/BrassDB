# BrassDB

Governed database access for the 'shiny' applications built by BRASS DIGITAL LAB.

BrassDB sits between 'shiny' modules and the database engines. Application code
calls `brass_*()` functions and never calls `DBI::dbConnect()` itself, so
pooling, transactions with retry, in-transaction audit, versioned migrations and
clinic scoping apply in one place, on SQLite and PostgreSQL.

Status: **version 0.2 (phase 2, migrations and portability)**. See `NEWS.md` for what it
contains and `DECISIONS.md` for the approved decisions.

## Use in a Shiny app

```r
library(BrassDB)

# once per R process, e.g. at the top of app.R
brass_pool(brass_config("sqlite", path = "data/clinic.db"))
# or: brass_config("postgres", dbname = "caims")  # host, user, password from BRASSDB_PG_* variables
shiny::onStop(function() brass_close())

server <- function(input, output, session) {
  observeEvent(input$pay, {
    brass_with_actor(session$userData$username, function() {
      brass_transaction(function() {
        inv <- brass_insert("invoices", list(patient_id = input$patient, total_amount = input$amount))
        brass_execute("INSERT INTO payments (invoice_id, amount) VALUES (?, ?)", list(inv, input$amount))
        brass_audit("payment_recorded", "caisse", record_id = inv, record_type = "invoice")
      })
    })
  })
}
```

Errors are classed (`brassdb_busy`, `brassdb_deadlock`, `brassdb_constraint`,
`brassdb_pool_exhausted`, ...), so a handler can catch them with
`tryCatch(..., brassdb_constraint = function(e) ...)`.

## Moving an existing app over (the transition API)

An app that already calls DBI directly can move one line at a time:

| Before | After |
|---|---|
| `con <- dbConnect(RSQLite::SQLite(), db_path)` | `con <- brass_connect(db_path)` |
| `dbDisconnect(con)` | `brass_release(con)` |
| `dbWithTransaction(con, {...})` | `brass_with_transaction(con, {...})` |
| `dbBegin(con)` / `dbCommit(con)` / `dbRollback(con)` | `brass_begin(con)` / `brass_commit(con)` / `brass_rollback(con)` |

The connection now comes from a bounded pool, one per database file, with the
engine defaults applied. Transactions start with `BEGIN IMMEDIATE` on SQLite,
and a helper that calls `brass_connect()` while one is open gets the same
connection, so it takes part in the transaction instead of waiting on its lock.
`options(brassdb.track_connections = TRUE)` and `brass_open_connections()` find
connections that are never released. CAIMS moved this way in phase 3.

### The same app on PostgreSQL (`sqlite_compat`)

A PostgreSQL pool configured with `sqlite_compat = TRUE` accepts the SQL the
app already writes for SQLite, so it can move to PostgreSQL before every
statement is rewritten:

```r
brass_pool(brass_config("postgres", dbname = "caims", sqlite_compat = TRUE,
                        local_tz = "Africa/Ouagadougou"))
brass_install_sqlite_compat()   # once per database: SQLite's functions in schema brass_compat
```

Each statement goes through `brass_sqlite_sql()` (`?` placeholders, `INSERT OR
IGNORE/REPLACE`, `PRAGMA`, `LIKE`, aliases, SQLite types in DDL,
`CURRENT_TIMESTAMP`), and `date()`, `datetime()`, `strftime()`, `julianday()`,
`substr()`, `printf()`, `group_concat()`, `ifnull()`, `last_insert_rowid()` and
friends answer as SQLite does. Transactions take one advisory lock, so writers
still go one at a time as with `BEGIN IMMEDIATE`. What it cannot hide (bare
columns in `GROUP BY`, aliases in `HAVING`, SQLite triggers) is ported by hand.
CAIMS moved this way in phase 4.

`options(brassdb.sqlite_to_postgres = list(config = cfg, template = "db"))`
sends every `brass_connect(path)` to its own PostgreSQL database copied from
`template`: an app's whole SQLite test suite then runs on PostgreSQL unchanged
(`brass_drop_redirected()` cleans up). `options(brassdb.compat_error_log =
file)` records each statement PostgreSQL refuses, with its rewritten SQL.

## Repository layout

| Path | What it holds |
|---|---|
| `R/`, `tests/` | The package and its tests (testthat edition 3), run on both engines |
| `.github/workflows/R-CMD-check.yaml` | R CMD check on Windows and Ubuntu; Ubuntu runs PostgreSQL 19 |
| `DECISIONS.md` | Decisions D1 to D4 and the standing rules |
| `inst/NOTICE` | Third-party licences of the imported packages |
| `tools/caims_sql_inventory.R` | Lists every database call in CAIMS |
| `inventory/caims_sql.csv` | The porting worklist for phases 3 and 4 (plus `_summary.txt`) |
| `tools/caims_copy_check.R` | Copies the CAIMS fixture to PostgreSQL and compares every table |
| `inventory/caims_postgres_schema.sql` | Translated CAIMS schema for review (plus `_columns.csv`) |
| `inventory/caims_copy_report.csv` | Row counts and checksums per table, SQLite vs PostgreSQL |
| `bench/caims_baseline.R` | Times the CAIMS suite and ten operations on the fixture |
| `bench/baseline_sqlite.csv` | The phase 0 baseline |
| `inst/sql/postgres_sqlite_compat.sql` | SQLite functions for PostgreSQL (`brass_install_sqlite_compat()`) |
| `tools/caims_pg_template.R` | Builds the CAIMS fixture as a PostgreSQL template for the suite |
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
