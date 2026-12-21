# Engine behind a pool name or SQLite path

Engine behind a pool name or SQLite path

## Usage

``` r
brass_engine(x = "default")
```

## Arguments

- x:

  A pool name, or a path as given to
  [`brass_connect()`](https://brassbe1982.github.io/BrassDB/reference/brass_connect.md).

## Value

`"sqlite"` or `"postgres"`.

## Examples

``` r
db <- tempfile(fileext = ".db")
con <- brass_connect(db)
brass_engine(db)
#> [1] "sqlite"
brass_release(con)
brass_close_path(db)
```
