# Which tables are clinic scoped

Which tables are clinic scoped

## Usage

``` r
brass_clinic_status(pool = "default")
```

## Arguments

- pool:

  Pool name.

## Value

A data frame: `table`, `has_column`, and on PostgreSQL `rls` (row level
security on), `forced` and `policy` (the `brass_clinic` policy exists).

## Examples

``` r
brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
brass_clinic_status()
#> [1] table      has_column
#> <0 rows> (or 0-length row.names)
brass_close()
```
