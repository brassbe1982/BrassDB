# Run code with a pooled connection

For the rare call that needs a raw DBI connection, such as
`dplyr::tbl()`. The connection goes back to the pool when `f` returns.
Inside
[`brass_transaction()`](https://brassbe1982.github.io/BrassDB/reference/brass_transaction.md)
it is the transaction's connection.

## Usage

``` r
brass_with_connection(f, pool = "default")
```

## Arguments

- f:

  A function taking one argument, the connection.

- pool:

  Pool name.

## Value

The value of `f`.

## Examples

``` r
brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
brass_execute("CREATE TABLE t (id INTEGER)")
#> [1] 0
brass_with_connection(function(con) DBI::dbListTables(con))
#> [1] "t"
brass_close()
```
