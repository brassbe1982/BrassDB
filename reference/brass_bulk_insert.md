# Load many rows at once

`brass_bulk_insert()` adds the rows of a data frame to a table in one
transaction: all of them or none. On PostgreSQL it streams them with
`COPY ... FROM STDIN`, the fastest way into the server (tens of
thousands of rows a second from R); on SQLite it uses one prepared
`INSERT` inside a single write transaction. Use it for imports,
migrations of a legacy system and nightly loads, never row by row in a
loop.

## Usage

``` r
brass_bulk_insert(table, data, chunk = 50000L, pool = "default")
```

## Arguments

- table:

  Table name.

- data:

  A data frame.

- chunk:

  Rows sent per round trip.

- pool:

  Pool name.

## Value

The number of rows added, invisibly.

## Details

PostgreSQL does not allow COPY into a table under row-level security
([`brass_clinic_scope()`](https://brassbe1982.github.io/BrassDB/reference/brass_clinic_scope.md))
for a login the policy applies to: there the rows go as multi-row
`INSERT` statements, still checked against the policy, so a row of
another clinic stops the whole load. Columns of `data` must exist in the
table; columns the table has and `data` lacks take their default.

Inside
[`brass_transaction()`](https://brassbe1982.github.io/BrassDB/reference/brass_transaction.md)
the load joins the open transaction.

## Examples

``` r
brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
brass_execute("CREATE TABLE readings (id INTEGER PRIMARY KEY, device TEXT, value REAL)")
#> [1] 0
brass_bulk_insert("readings", data.frame(device = "a", value = runif(1000)))
brass_query("SELECT COUNT(*) AS n FROM readings")
#>      n
#> 1 1000
brass_close()
```
