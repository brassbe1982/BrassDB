# Getting started with BrassDB

BrassDB is the database layer for ‘shiny’ applications. The application
calls `brass_*()` functions and never
[`DBI::dbConnect()`](https://dbi.r-dbi.org/reference/dbConnect.html)
itself. Pooling, transactions with retry, audit, migrations and clinic
scoping then apply in one place, on SQLite and on PostgreSQL alike.

This vignette runs on a temporary SQLite file, so every chunk can be run
as is.

## One pool per process

``` r

library(BrassDB)
path <- tempfile(fileext = ".db")
brass_pool(brass_config("sqlite", path = path))
h <- brass_health()
h[c("ok", "engine")]
#> $ok
#> [1] TRUE
#> 
#> $engine
#> [1] "sqlite"
```

In a Shiny app, create the pool once at the top of `app.R` and close it
when the app stops: `shiny::onStop(function() brass_close())`. On
PostgreSQL the same call takes
`brass_config("postgres", dbname = "caims")`. Host, user and password
come from the `BRASSDB_PG_*` environment variables, so no secret is
written in the code.

## Versioned migrations

Schema changes are numbered files in one folder.
[`brass_migrate()`](https://brassbe1982.github.io/BrassDB/reference/brass_migrate.md)
applies the ones that are new, each in its own transaction, and records
them in `schema_migrations`.

``` r

dir <- file.path(tempdir(), "migrations")
dir.create(dir, showWarnings = FALSE)
writeLines(c(
  "CREATE TABLE patients (id INTEGER PRIMARY KEY, full_name TEXT NOT NULL);",
  "CREATE TABLE invoices (id INTEGER PRIMARY KEY, patient_id INTEGER, total REAL);"
), file.path(dir, "0001_base.sql"))
brass_migrate(dir)
#>         key          file
#> 1 0001_base 0001_base.sql
#>                                                           checksum
#> 1 19d928560dda2f994dae71cd8d9e7d0ab58de9ed9dd3702c09d87db61c4955a3
brass_migration_status(dir)
#>         key          file   state          applied_at
#> 1 0001_base 0001_base.sql applied 2026-12-21 21:25:21
```

Where the SQL differs between engines, write `0002_x.sqlite.sql` and
`0002_x.postgres.sql`; the file for the pool’s engine is used.

## Queries and transactions

``` r

brass_audit_setup()
id <- brass_with_actor("reception.1", function() {
  brass_transaction(function() {
    p <- brass_insert("patients", list(full_name = "Test Patient"))
    brass_execute("INSERT INTO invoices (patient_id, total) VALUES (?, ?)", list(p, 5000))
    brass_audit("invoice_created", "billing", record_id = p, record_type = "patient")
    p
  })
})
brass_query("SELECT p.full_name, i.total FROM invoices i JOIN patients p ON p.id = i.patient_id")
#>      full_name total
#> 1 Test Patient  5000
```

Everything in
[`brass_transaction()`](https://brassbe1982.github.io/BrassDB/reference/brass_transaction.md)
commits together or not at all. A busy database or a deadlock is retried
with backoff. The audit row is written in the same transaction as the
change it describes.

Errors are classed, so a handler can react to the kind of failure:

``` r

tryCatch(
  brass_execute("INSERT INTO patients (id, full_name) VALUES (?, ?)", list(id, "Duplicate")),
  brassdb_constraint = function(e) "already exists"
)
#> [1] "already exists"
```

## Watching the pool

``` r

brass_metrics()[, c("pool", "engine", "queries", "query_ms_p95", "commits", "rollbacks")]
#>      pool engine queries query_ms_p95 commits rollbacks
#> 1 default sqlite      16    0.7237196       2         0
```

[`brass_metrics_write()`](https://brassbe1982.github.io/BrassDB/reference/brass_metrics_write.md)
appends the same row to a file or table on a timer, so the latency of
the app can be followed over weeks.

## Next steps

- [`vignette("postgres-migration", package = "BrassDB")`](https://brassbe1982.github.io/BrassDB/articles/postgres-migration.md):
  move an existing SQLite app to PostgreSQL.
- [`vignette("clinics-documents-jobs", package = "BrassDB")`](https://brassbe1982.github.io/BrassDB/articles/clinics-documents-jobs.md):
  several sites in one database, a document store and background jobs.
