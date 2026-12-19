# BrassDB

Governed database access for the 'shiny' applications built by BRASS DIGITAL LAB.

BrassDB sits between 'shiny' modules and the database engines. Application code
calls `brass_*()` functions and never calls `DBI::dbConnect()` itself, so
pooling, transactions with retry, in-transaction audit, versioned migrations and
clinic scoping apply in one place, on SQLite and PostgreSQL.

Status: **version 0.6 (phase 7 preparation; 1.0 follows 30 days of CAIMS in production)**. Start with `vignette("BrassDB")`. See `NEWS.md` for what it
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

## Clinics, documents and background jobs

One database serves one customer; each site has a `clinic_id`.

```r
brass_pool(brass_config("postgres", dbname = "caims", user = "caims_app", clinic_id = 1))
brass_clinic_scope(c("patients", "invoices"), existing = 1)   # once, as the table owner (a migration)
brass_query("SELECT * FROM patients")                          # clinic 1's rows only
brass_with_clinic(2, function() brass_query("SELECT * FROM patients"))
```

On PostgreSQL the scope is a row-level security policy, so it holds for every
query the app sends, joins and aggregates included, and fails closed (no clinic
set: no rows). The tables' owner bypasses it; the app must use another login.

Files go to a content-addressed store, with metadata in `brass_documents`:

```r
options(brassdb.document_root = "/srv/caims/documents")
d <- brass_document_put(input$file$datapath, original_name = input$file$name,
                        category = "employee", owner_type = "employee", owner_id = emp_id)
brass_document_get(d$id, dest = file)          # in a downloadHandler(); checks the hash
brass_document_reconcile(fix = TRUE)           # nightly: orphans, missing and damaged files
```

Long work runs in a worker process instead of the Shiny session:

```r
id <- brass_job_submit("annual_report", list(year = 2026))     # in the app
brass_job_worker(list(annual_report = function(p, job) build_report(p$year)))   # in the worker
brass_job_status(id)$status; brass_job_result(id)
```

## Scale and one-pack deployment (0.7.0)

- `brass_config(write_lock = "none")` lets PostgreSQL writers run side by
  side; `brass_next_number()` (gap-free invoice and receipt numbers) and
  `brass_lock()` order only what must be ordered;
  `brass_scan_serial_patterns()` finds the code to change first.
- `brass_workload_pools()` and `brass_with_workload("report", ...)` keep
  reports and jobs off the connections payments use; `brass_pool_budget()`
  sizes them for N processes.
- `brass_heartbeat()` / `brass_runtime_status()` see every R process;
  `brass_doctor()` checks a server end to end.
- `brass_pack()` builds one offline install pack per platform release:
  Docker Compose or native systemd, N R processes behind nginx with sticky
  sessions, PostgreSQL logins, backups, migrations, rolling upgrades. See
  `vignette("scale-and-pack")`.

## Live data and analytics (0.8.0)

- `brass_emit()` records an event in the business transaction;
  `brass_outbox_worker()` delivers it after commit, with retries.
- `brass_live_query()` refreshes a Shiny screen when another user commits.
- `brass_analytics()` runs dashboards on DuckDB extracts, cached, scoped by
  clinic. See `vignette("live-and-analytics")`.

## Platform kit (0.9.0)

- `brass_new_platform()` starts a new BRASS platform with all of the above
  in place, plus its worker, tests and pack script.
- `brass_audit_seal()` / `brass_audit_verify()`: a tamper-evident audit log.
- `brass_document_policy()` and `brass_scan_clamav()`: virus scanning and a
  per-document access rule.
- `brass_export()`: CSV, Excel and Parquet exports as background jobs. See
  `vignette("platform-kit")`.

The operations cockpit is in the separate, proprietary BrassDB.enterprise
package.

## Repository layout

| Path | What it holds |
|---|---|
| `R/`, `tests/` | The package and its tests (testthat edition 3), run on both engines |
| `.github/workflows/R-CMD-check.yaml` | R CMD check on Windows and Ubuntu; Ubuntu runs PostgreSQL 19 |
| `DECISIONS.md` | Decisions D1 to D8, the fork gates and the standing rules |
| `vignettes/` | Getting started; moving a SQLite app to PostgreSQL; clinics, documents and jobs |
| `_pkgdown.yml` | The reference site (`pkgdown::build_site()`) |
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
