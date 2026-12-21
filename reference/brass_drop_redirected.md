# Drop the PostgreSQL databases made for redirected SQLite paths

Drop the PostgreSQL databases made for redirected SQLite paths

## Usage

``` r
brass_drop_redirected(config)
```

## Arguments

- config:

  A PostgreSQL
  [`brass_config()`](https://brassbe1982.github.io/BrassDB/reference/brass_config.md)
  with rights to drop databases.

## Value

The names of the databases dropped, invisibly.

## Examples

``` r
if (FALSE) { # interactive() && nzchar(Sys.getenv("BRASSDB_PG_HOST"))
# drops the databases that redirected SQLite files were copied to
brass_drop_redirected(brass_config("postgres"))
}
```
