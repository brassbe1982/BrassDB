# Lock one key for the rest of a transaction

Orders the transactions that touch the same thing (an invoice series, a
patient's account, a stock item) without making every writer wait. Two
transactions that lock the same `key` run one after the other;
transactions with different keys run side by side. The lock is released
at commit or rollback.

## Usage

``` r
brass_lock(key, pool = "default")
```

## Arguments

- key:

  A string naming what is locked, for example `"invoice:2027"` or
  `paste0("patient:", id)`.

- pool:

  Pool name.

## Value

`TRUE` invisibly.

## Details

On PostgreSQL this is `pg_advisory_xact_lock()` on a 64-bit hash of
`key`. On SQLite it does nothing: `BEGIN IMMEDIATE` already lets one
writer in at a time.

Use it with `brass_config(write_lock = "none")`, which drops the
database-wide lock that SQLite-style code needs.

## Examples

``` r
brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
brass_transaction(function() {
  brass_lock("invoice:2027")
  # read the last number and write the next one
})
#> [1] TRUE
brass_close()
```
