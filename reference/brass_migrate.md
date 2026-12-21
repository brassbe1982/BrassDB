# Apply versioned migrations

Reads migration files from `dir`, applies the ones not yet recorded, in
order, and records each in the `schema_migrations` table. That table has
the same columns as the CAIMS registry, plus a `checksum` column, so an
existing CAIMS database keeps its history.

## Usage

``` r
brass_migrate(
  dir,
  pool = "default",
  target = NULL,
  dry_run = FALSE,
  applied_by = "BrassDB",
  app_version = NA_character_,
  envir = parent.frame()
)
```

## Arguments

- dir:

  Folder holding the migration files.

- pool:

  Pool name.

- target:

  Stop after this key, or `NULL` to apply all.

- dry_run:

  If `TRUE`, report what would run without changing anything.

- applied_by, app_version:

  Recorded in the registry.

- envir:

  Parent environment for R migrations.

## Value

A data frame of the migrations applied (or, with `dry_run`, pending).

## Details

File names: `NNNN_name.sql` runs on every engine. Where the SQL differs,
write `NNNN_name.sqlite.sql` and `NNNN_name.postgres.sql`; the file for
the pool's engine wins over the shared one. `NNNN` orders the
migrations, and `NNNN_name` is the key stored in the registry.

A migration can also be R code, `NNNN_name.R` (or `.sqlite.R`,
`.postgres.R`), for changes SQL cannot express on its own: a column
added only when missing, a data fix computed in R, or a legacy
initialisation routine taken over as the baseline. The file is evaluated
in a new environment whose parent is `envir`, with `con` (the
transaction's connection) and `pool` (the pool name) defined. Code in it
that calls
[`brass_connect()`](https://brassbe1982.github.io/BrassDB/reference/brass_connect.md)
on the same pool gets the same connection, so it runs in the migration's
transaction.

Each migration runs in its own transaction together with its registry
row, so a failure leaves neither half-applied. A lock stops two
processes from migrating at once: `pg_advisory_xact_lock()` on
PostgreSQL, the write lock of `BEGIN IMMEDIATE` on SQLite. A migration
already applied whose file has since changed raises
`brassdb_migration_changed`: write a new migration instead of editing an
old one.

## Examples

``` r
dir <- file.path(tempdir(), "migrate-example")
dir.create(dir, showWarnings = FALSE)
writeLines("CREATE TABLE notes (id INTEGER PRIMARY KEY, body TEXT)",
           file.path(dir, "0001_notes.sql"))
brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
brass_migrate(dir, dry_run = TRUE)
#>          key           file
#> 1 0001_notes 0001_notes.sql
#>                                                           checksum
#> 1 fb07cbc12af91989afe17460f0145dcdb9a7d2693d146c8ce740de579b05be79
brass_migrate(dir)
#>          key           file
#> 1 0001_notes 0001_notes.sql
#>                                                           checksum
#> 1 fb07cbc12af91989afe17460f0145dcdb9a7d2693d146c8ce740de579b05be79
brass_close()
```
