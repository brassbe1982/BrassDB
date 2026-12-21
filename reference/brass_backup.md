# Back up a database online

SQLite: copies the live database with SQLite's online backup interface
(safe while the app is writing, unlike
[`file.copy()`](https://rdrr.io/r/base/files.html)), then runs
`PRAGMA integrity_check` on the copy. PostgreSQL: runs `pg_dump` in
custom format, then lists the archive with `pg_restore --list` to prove
it reads.

## Usage

``` r
brass_backup(file, pool = "default", pg_dump = Sys.which("pg_dump"))
```

## Arguments

- file:

  Destination file.

- pool:

  Pool name.

- pg_dump:

  Path to `pg_dump` (PostgreSQL only).

## Value

The manifest as a list, invisibly.

## Details

A manifest (`<file>.manifest`, DCF) is written beside the backup with
the engine, time, size, SHA-256 and the row count of every table. The
counts describe the backup itself, also while the app is writing: on
PostgreSQL they are read in the snapshot `pg_dump` exports from, on
SQLite in the copy.
[`brass_restore()`](https://brassbe1982.github.io/BrassDB/reference/brass_restore.md)
checks it before touching live data.

## Examples

``` r
db <- tempfile(fileext = ".db")
brass_pool(brass_config("sqlite", path = db))
brass_execute("CREATE TABLE t (id INTEGER PRIMARY KEY, v TEXT)")
#> [1] 0
brass_execute("INSERT INTO t (v) VALUES ('a')")
#> [1] 1
file <- file.path(tempdir(), "backup-example.db")
unlink(file)
brass_backup(file)
brass_check_backup(file)
#> [1] TRUE
brass_close()
```
