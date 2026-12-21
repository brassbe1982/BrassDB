# Write a metrics snapshot to a table

The optional table sink. Appends one row of
[`brass_metrics()`](https://brassbe1982.github.io/BrassDB/reference/brass_metrics.md)
to `table`, creating it on first use.

## Usage

``` r
brass_metrics_write(table = "brass_metrics", pool = "default")
```

## Arguments

- table:

  Table name.

- pool:

  Pool name.

## Value

`TRUE` invisibly.

## Examples

``` r
brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
brass_query("SELECT 1")
#>   1
#> 1 1
brass_metrics_write()
brass_query("SELECT COUNT(*) AS n FROM brass_metrics")
#>   n
#> 1 1
brass_close()
```
