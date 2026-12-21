# Open a bounded connection pool

Creates one pool for an R process and registers it under `name`. Every
connection the pool opens gets the engine defaults from `config` (WAL,
busy timeout and foreign keys on SQLite; statement, lock and
idle-in-transaction timeouts on PostgreSQL).

## Usage

``` r
brass_pool(config, name = "default", replace = FALSE)
```

## Arguments

- config:

  A
  [`brass_config()`](https://brassbe1982.github.io/BrassDB/reference/brass_config.md)
  object.

- name:

  Name to register the pool under. Most apps use one pool, `"default"`.

- replace:

  If `TRUE`, close and replace a pool already registered under `name`.

## Value

The pool name, invisibly.

## Details

Call it once at app start-up (for example at the top of `app.R` or
`global.R`), and
[`brass_close()`](https://brassbe1982.github.io/BrassDB/reference/brass_close.md)
in `onStop()`.

## Examples

``` r
cfg <- brass_config("sqlite", path = tempfile(fileext = ".db"))
brass_pool(cfg)
brass_query("SELECT 1 AS one")
#>   one
#> 1   1
brass_close()
```
