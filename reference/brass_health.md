# Health check

Runs `SELECT 1` through the pool and reports the result with the pool's
state.

## Usage

``` r
brass_health(pool = "default")
```

## Arguments

- pool:

  Pool name.

## Value

A list with `ok`, `latency_ms`, `engine`, `error` and the metrics.

## Examples

``` r
brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
brass_health()
#> $ok
#> [1] TRUE
#> 
#> $latency_ms
#> [1] 1.186132
#> 
#> $engine
#> [1] "sqlite"
#> 
#> $error
#> [1] NA
#> 
#> $metrics
#>      pool engine               since queries query_ms_p50 query_ms_p95
#> 1 default sqlite 2026-12-21 20:30:03       1    0.2839565    0.2839565
#>   query_ms_max checkouts checkout_wait_ms_p95 commits rollbacks retries errors
#> 1    0.2839565         1            0.6008148       0         0       0      0
#>   error_classes connections_free connections_taken pool_max
#> 1                              1                 0       10
#> 
brass_close()
```
