# Close a pool

Close a pool

## Usage

``` r
brass_close(name = "default")
```

## Arguments

- name:

  Pool name, or `NULL` to close every pool.

## Value

`TRUE` invisibly.

## Examples

``` r
brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
brass_pools()
#> [1] "default"
brass_close()
brass_pools()
#> character(0)
```
