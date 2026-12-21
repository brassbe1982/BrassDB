# Check a SQLite file before using it

Opens the file read-only, runs `PRAGMA integrity_check`, and checks that
the given tables exist. For backup files and uploads, which are not
pooled.

## Usage

``` r
brass_check_sqlite_file(file, tables = NULL)
```

## Arguments

- file:

  SQLite file.

- tables:

  Tables that must exist.

## Value

`TRUE` if the file passes, `FALSE` otherwise.

## Examples

``` r
db <- tempfile(fileext = ".db")
brass_pool(brass_config("sqlite", path = db))
brass_execute("CREATE TABLE t (id INTEGER)")
#> [1] 0
brass_close()
brass_check_sqlite_file(db)
#> [1] TRUE
brass_check_sqlite_file(db, tables = "missing")
#> [1] FALSE
```
