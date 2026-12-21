# Pooled connections for legacy code

The transition API for an app that still calls DBI directly. Replace
`dbConnect(RSQLite::SQLite(), db_path)` with `brass_connect(db_path)`
and `dbDisconnect(con)` with `brass_release(con)`: the code keeps its
DBI calls, and the connection now comes from a bounded pool with the
engine defaults applied.

## Usage

``` r
brass_connect(x = "default")

brass_release(con)
```

## Arguments

- x:

  A pool name, or a SQLite file path.

- con:

  A connection from `brass_connect()`.

## Value

`brass_connect()`: a DBI connection. `brass_release()`: `TRUE`
invisibly.

## Details

`brass_connect()` accepts a pool name, or the path of a SQLite file. For
a path, it opens (once) a pool registered under
`"sqlite:<normalised path>"`, configured from
`options(brassdb.sqlite_defaults = list(...))`, a list of
[`brass_config()`](https://brassbe1982.github.io/BrassDB/reference/brass_config.md)
arguments. Foreign keys stay off by default on these pools, as they were
for the legacy code (SQLite's own default).

`brass_release()` is safe to call more than once, and on a connection
that did not come from a pool (it then disconnects it). A connection
released with an open transaction is rolled back first, so the next user
never inherits half a transaction.

Inside
[`brass_transaction()`](https://brassbe1982.github.io/BrassDB/reference/brass_transaction.md)
on the same pool, `brass_connect()` returns the transaction's connection
and `brass_release()` leaves it alone.

## Examples

``` r
path <- tempfile(fileext = ".db")
con <- brass_connect(path)
DBI::dbExecute(con, "CREATE TABLE t (v INTEGER)")
#> [1] 0
brass_release(con)
brass_release(con)  # a second release does nothing
brass_close_path(path)
```
