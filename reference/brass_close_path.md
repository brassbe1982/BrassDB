# Close the pool of a SQLite file

Call before replacing or deleting the file itself.

## Usage

``` r
brass_close_path(path)
```

## Arguments

- path:

  SQLite file path.

## Value

`TRUE` invisibly.

## Examples

``` r
db <- tempfile(fileext = ".db")
con <- brass_connect(db)
brass_release(con)
brass_close_path(db)
```
