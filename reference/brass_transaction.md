# Run code in a transaction

Checks out one connection, opens a transaction and runs `code` with
every `brass_*()` call pinned to that connection. The transaction
commits when `code` returns and rolls back when it raises an error.

## Usage

``` r
brass_transaction(
  code,
  pool = "default",
  isolation = c("read committed", "repeatable read", "serializable"),
  sqlite_mode = c("immediate", "deferred")
)

brass_in_transaction(pool = "default")
```

## Arguments

- code:

  A function with no arguments, or one argument that receives the
  connection.

- pool:

  Pool name.

- isolation:

  PostgreSQL isolation level: `"read committed"` (default),
  `"repeatable read"` or `"serializable"`. Ignored on SQLite.

- sqlite_mode:

  `"immediate"` (default) or `"deferred"`, for read-only work.

## Value

The value of `code`.

`brass_in_transaction()`: `TRUE` when a transaction is open on the pool.

## Details

A nested `brass_transaction()` becomes a savepoint: its failure rolls
back only its own work, then the error continues to the outer
transaction.

The outermost transaction is retried as a whole, at most `max_retries`
times with backoff, when it fails with `brassdb_busy` (SQLite),
`brassdb_deadlock` (PostgreSQL 40P01) or `brassdb_serialization`
(PostgreSQL 40001). Other errors are never retried. Because `code` can
run more than once, keep side effects outside the database (sending a
message, writing a file) after the transaction returns.

On SQLite the transaction starts with `BEGIN IMMEDIATE`, which takes the
write lock at the start, so two writers cannot deadlock on a lock
upgrade.

## Examples

``` r
brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
brass_execute("CREATE TABLE acct (id INTEGER PRIMARY KEY, bal REAL)")
#> [1] 0
brass_transaction(function() {
  brass_execute("INSERT INTO acct (bal) VALUES (?)", list(100))
  brass_execute("INSERT INTO acct (bal) VALUES (?)", list(-100))
})
#> [1] 1
brass_query("SELECT SUM(bal) AS total FROM acct")
#>   total
#> 1     0
brass_close()
```
