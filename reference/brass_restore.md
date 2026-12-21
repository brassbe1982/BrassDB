# Restore a database from a BrassDB backup

Verifies the backup first: its manifest, SHA-256, and an engine check
(`PRAGMA integrity_check` on SQLite, `pg_restore --list` on PostgreSQL).
Live data is replaced only if every check passes. By default a safety
backup of the current database is taken first.

## Usage

``` r
brass_restore(
  file,
  pool = "default",
  safety_backup = TRUE,
  require_manifest = TRUE,
  pg_restore = Sys.which("pg_restore")
)
```

## Arguments

- file:

  A backup written by
  [`brass_backup()`](https://brassbe1982.github.io/BrassDB/reference/brass_backup.md).

- pool:

  Pool name.

- safety_backup:

  Take a backup of the current data first. Its path is returned.

- require_manifest:

  If `FALSE`, a SQLite file without a manifest (for example an older
  backup made by [`file.copy()`](https://rdrr.io/r/base/files.html)) is
  accepted after `PRAGMA integrity_check` passes.

- pg_restore:

  Path to `pg_restore` (PostgreSQL only).

## Value

A list: `restored` (`TRUE`), `tables` (row counts after restore),
`safety_backup` (path or `NA`).

## Details

SQLite: the backup is copied into the live file through the online
backup interface, so pooled connections stay valid and see the restored
data. PostgreSQL: `pg_restore --clean --if-exists --single-transaction`,
so a failure leaves the database as it was.

## Examples

``` r
brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
brass_execute("CREATE TABLE t (id INTEGER PRIMARY KEY, v TEXT)")
#> [1] 0
brass_execute("INSERT INTO t (v) VALUES ('kept')")
#> [1] 1
file <- file.path(tempdir(), "restore-example.db")
unlink(file)
brass_backup(file)
brass_execute("DELETE FROM t")
#> [1] 1
brass_restore(file, safety_backup = FALSE)
#> $restored
#> [1] TRUE
#> 
#> $tables
#> t 
#> 1 
#> 
#> $safety_backup
#> [1] NA
#> 
brass_query("SELECT v FROM t")
#>      v
#> 1 kept
brass_close()
```
