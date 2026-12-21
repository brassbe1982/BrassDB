# Prepare a database for the assistant

Creates `brass_chat_log`, the record of every statement the assistant
runs. On PostgreSQL, with `role`, it also creates a role without login
that can only `SELECT` `tables`, grants it to the app's login, and
records it for the pool, so
[`brass_chat()`](https://brassbe1982.github.io/BrassDB/reference/brass_chat.md)
runs every statement under it. Run it from a migration, again whenever
the list of tables changes.

## Usage

``` r
brass_chat_setup(tables = NULL, role = NULL, pool = "default")
```

## Arguments

- tables:

  Tables the role may read (PostgreSQL, with `role`).

- role:

  Name of the role, such as `"<app>_ask"`. `NULL`: no role.

- pool:

  Pool name.

## Value

`TRUE`, invisibly.

## Examples

``` r
brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
brass_execute("CREATE TABLE visits (id INTEGER PRIMARY KEY, day TEXT)")
#> [1] 0
brass_chat_setup(tables = "visits")
brass_close()
```
