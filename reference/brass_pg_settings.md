# PostgreSQL memory settings for a server

Starting values for the settings that matter most on a dedicated server,
from its memory and connection limit: `shared_buffers` a quarter of the
memory, `effective_cache_size` three quarters, `work_mem` what is left
per connection (between 4 MB and 64 MB), `maintenance_work_mem` a
twentieth (64 MB to 2 GB). Give the result to
[`brass_pack()`](https://brassbe1982.github.io/BrassDB/reference/brass_pack.md)'s
`pg_settings`, and measure before changing them further.

## Usage

``` r
brass_pg_settings(memory_gb, max_connections = 100L)
```

## Arguments

- memory_gb:

  Memory for PostgreSQL on the server, in GB (all of it on a database
  server; less when the app processes run there too).

- max_connections:

  PostgreSQL `max_connections`.

## Value

A named character vector of settings.

## Examples

``` r
brass_pg_settings(16, max_connections = 100)
#>       shared_buffers effective_cache_size             work_mem 
#>             "4096MB"            "12288MB"               "40MB" 
#> maintenance_work_mem 
#>              "819MB" 
```
