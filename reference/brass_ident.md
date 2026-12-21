# Quote an identifier for the pool's engine

Use for table or column names that come from code paths you do not fully
control. Values never go through this; they go in `params`.

## Usage

``` r
brass_ident(x, pool = "default")
```

## Arguments

- x:

  Character vector of identifiers.

- pool:

  Pool name.

## Value

A character vector of quoted identifiers.

## Examples

``` r
brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
brass_ident("order")
#> [1] "`order`"
brass_close()
```
