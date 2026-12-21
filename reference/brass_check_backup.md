# Check a backup file before restoring it

For a SQLite pool, the file is a SQLite database: it is opened
read-only, checked with `PRAGMA integrity_check`, and must hold
`tables`. For a PostgreSQL pool, the file is a `pg_dump` archive:
`pg_restore --list` must read it and list the data of `tables`.

## Usage

``` r
brass_check_backup(file, pool = "default", tables = NULL)
```

## Arguments

- file:

  Backup file, as written by
  [`brass_backup()`](https://brassbe1982.github.io/BrassDB/reference/brass_backup.md).

- pool:

  Pool the backup would be restored into.

- tables:

  Tables that must be in the backup.

## Value

`TRUE` if the file passes, `FALSE` otherwise.

## Examples

``` r
brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
brass_execute("CREATE TABLE t (id INTEGER PRIMARY KEY)")
#> [1] 0
file <- file.path(tempdir(), "check-example.db")
unlink(file)
brass_backup(file)
brass_check_backup(file)
#> [1] TRUE
brass_check_backup(file, tables = "t")
#> [1] TRUE
brass_close()
```
