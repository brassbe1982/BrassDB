# Pool metrics

Counters since the pool opened (or since `brass_metrics_reset()`), and
latency percentiles over the last 1,000 queries and checkouts.

## Usage

``` r
brass_metrics(pool = "default")

brass_metrics_reset(pool = "default")
```

## Arguments

- pool:

  Pool name.

## Value

A one-row data frame.

## Examples

``` r
brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
brass_query("SELECT 1")
#>   1
#> 1 1
str(brass_metrics())
#> 'data.frame':    1 obs. of  17 variables:
#>  $ pool                : chr "default"
#>  $ engine              : chr "sqlite"
#>  $ since               : POSIXct, format: "2026-12-21 21:25:13"
#>  $ queries             : int 1
#>  $ query_ms_p50        : num 0.202
#>  $ query_ms_p95        : num 0.202
#>  $ query_ms_max        : num 0.202
#>  $ checkouts           : int 1
#>  $ checkout_wait_ms_p95: num 0.468
#>  $ commits             : int 0
#>  $ rollbacks           : int 0
#>  $ retries             : int 0
#>  $ errors              : int 0
#>  $ error_classes       : chr ""
#>  $ connections_free    : num 1
#>  $ connections_taken   : num 0
#>  $ pool_max            : int 10
brass_metrics_reset()
brass_close()
```
