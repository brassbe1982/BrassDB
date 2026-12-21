# Transactions on a legacy connection

Drop-in replacements for
[`DBI::dbWithTransaction()`](https://dbi.r-dbi.org/reference/dbWithTransaction.html),
[`DBI::dbBegin()`](https://dbi.r-dbi.org/reference/transactions.html),
[`DBI::dbCommit()`](https://dbi.r-dbi.org/reference/transactions.html)
and
[`DBI::dbRollback()`](https://dbi.r-dbi.org/reference/transactions.html)
on a connection from
[`brass_connect()`](https://brassbe1982.github.io/BrassDB/reference/brass_connect.md).

## Usage

``` r
brass_with_transaction(con, code, sqlite_mode = c("immediate", "deferred"))

brass_begin(con, sqlite_mode = c("immediate", "deferred"))

brass_commit(con)

brass_rollback(con)
```

## Arguments

- con:

  A connection from
  [`brass_connect()`](https://brassbe1982.github.io/BrassDB/reference/brass_connect.md).
  Other DBI connections work too, without the pooling behaviour.

- code:

  Code to run; its value is returned. As with
  [`DBI::dbWithTransaction()`](https://dbi.r-dbi.org/reference/dbWithTransaction.html),
  it is evaluated in the calling environment.

- sqlite_mode:

  `"immediate"` (default) or `"deferred"`.

## Value

`brass_with_transaction()`: the value of `code`. The others: `TRUE`
invisibly.

## Details

On SQLite the transaction starts with `BEGIN IMMEDIATE`: it takes the
write lock at the start and waits up to `busy_timeout_ms` for it,
instead of failing with "database is locked" when a read turns into a
write.

While it is open,
[`brass_connect()`](https://brassbe1982.github.io/BrassDB/reference/brass_connect.md)
on the same pool returns this same connection, so helpers that open
their own connection (an audit log writer, a posting routine) take part
in the transaction instead of waiting on its lock. A nested
`brass_with_transaction()` becomes a savepoint.

A `brass_begin()` transaction whose connection is released before
`brass_commit()` or `brass_rollback()` is rolled back.

## Examples

``` r
path <- tempfile(fileext = ".db")
con <- brass_connect(path)
DBI::dbExecute(con, "CREATE TABLE t (v INTEGER)")
#> [1] 0
brass_with_transaction(con, {
  DBI::dbExecute(con, "INSERT INTO t VALUES (1)")
  inner <- brass_connect(path)          # the same connection
  DBI::dbExecute(inner, "INSERT INTO t VALUES (2)")
  brass_release(inner)                  # leaves the transaction open
})
#> [1] TRUE
DBI::dbGetQuery(con, "SELECT COUNT(*) AS n FROM t")
#>   n
#> 1 2
brass_release(con)
brass_close_path(path)
```
