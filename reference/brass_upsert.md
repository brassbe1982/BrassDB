# Insert or update one row

`INSERT ... ON CONFLICT (...) DO UPDATE`, which SQLite (3.24 or later)
and PostgreSQL both accept. It replaces `INSERT OR REPLACE`, which
deletes and re-inserts the row (new key, cascades fire), and, with
`update = character()`, `INSERT OR IGNORE`.

## Usage

``` r
brass_upsert(table, values, conflict, update = NULL, pool = "default")
```

## Arguments

- table:

  Table name.

- values:

  Named list of column values.

- conflict:

  Columns of the unique key that decides a conflict.

- update:

  Columns to overwrite on conflict. Default: every column in `values`
  that is not in `conflict`.
  [`character()`](https://rdrr.io/r/base/character.html) keeps the
  existing row.

- pool:

  Pool name.

## Value

The number of rows inserted or updated.

## Examples

``` r
brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
brass_execute("CREATE TABLE settings (key TEXT PRIMARY KEY, value TEXT)")
#> [1] 0
brass_upsert("settings", list(key = "clinic_name", value = "Centre"), conflict = "key")
#> [1] 1
brass_upsert("settings", list(key = "clinic_name", value = "Clinique du Centre"),
             conflict = "key")
#> [1] 1
brass_query("SELECT * FROM settings")
#>           key              value
#> 1 clinic_name Clinique du Centre
brass_close()
```
