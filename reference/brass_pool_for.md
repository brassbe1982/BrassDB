# Pool name for a SQLite file

Opens the pool for `path` if needed and returns its name, for use as the
`pool` argument of
[`brass_query()`](https://brassbe1982.github.io/BrassDB/reference/brass_query.md),
[`brass_transaction()`](https://brassbe1982.github.io/BrassDB/reference/brass_transaction.md)
and the others.

## Usage

``` r
brass_pool_for(path)
```

## Arguments

- path:

  SQLite file path.

## Value

The pool name.

## Examples

``` r
db <- tempfile(fileext = ".db")
con <- brass_connect(db)
brass_pool_for(db)
#> [1] "sqlite:/tmp/RtmpcJNB8B/file18c522307da5.db"
brass_release(con)
brass_close_path(db)
```
