# Gap-free numbers for invoices, receipts and other series

Returns the next number of `series` and records it in the same
transaction. Two sessions never get the same number, and a rolled-back
transaction gives its number back, so the series has no gaps (accounting
rules such as OHADA require that of invoice numbers). Only transactions
on the same series wait for each other.

## Usage

``` r
brass_next_number(series, start = 1, pool = "default")
```

## Arguments

- series:

  Name of the series, for example `"invoice:2027"`.

- start:

  First number of a new series.

- pool:

  Pool name.

## Value

The number, a double.

## Details

This replaces `SELECT MAX(number) + 1`, which is safe on SQLite only
because SQLite lets one writer in at a time.

The counters live in `brass_counters` (`series`, `value`, `updated_at`),
created on first use. A new series starts at `start`.

## Examples

``` r
brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
brass_transaction(function() brass_next_number("receipt"))
#> [1] 1
brass_transaction(function() brass_next_number("receipt"))
#> [1] 2
brass_close()
```
