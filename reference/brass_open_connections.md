# Connections checked out with brass_connect() and not yet released

A leak finder for the move to pooled connections. With
`options(brassdb.track_connections = TRUE)`,
[`brass_connect()`](https://brassbe1982.github.io/BrassDB/reference/brass_connect.md)
records the call that asked for each connection; this lists the ones
still out.

## Usage

``` r
brass_open_connections()
```

## Value

A data frame: pool, since, caller.

## Examples

``` r
old <- options(brassdb.track_connections = TRUE)
db <- tempfile(fileext = ".db")
con <- brass_connect(db)
brass_open_connections()
#>                                         pool               since
#> 1 sqlite:/tmp/RtmpDGWt1G/file19af2814dc37.db 2026-12-21 20:30:05
#>                                                            caller
#> 1 withOneRestart > doWithOneRestart > with_handlers > withVisible
brass_release(con)
brass_open_connections()
#> [1] pool   since  caller
#> <0 rows> (or 0-length row.names)
brass_close_path(db)
options(old)
```
