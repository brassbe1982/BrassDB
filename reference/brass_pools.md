# List the open pools

List the open pools

## Usage

``` r
brass_pools()
```

## Value

A character vector of pool names.

## Examples

``` r
brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
brass_pools()
#> [1] "default"
brass_close()
```
