# Insert one row and return its new key

Builds `INSERT ... RETURNING` with quoted identifiers and parameters,
which works on SQLite (3.35 or later) and PostgreSQL. It replaces
`SELECT last_insert_rowid()`, which is SQLite-only and unsafe on a
shared connection.

## Usage

``` r
brass_insert(table, values, key = "id", pool = "default")
```

## Arguments

- table:

  Table name.

- values:

  A named list (or one-row data frame) of column values.

- key:

  Column to return, usually the identity column.

- pool:

  Pool name.

## Value

The value of `key` for the new row.

## Examples

``` r
brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
brass_execute("CREATE TABLE t (id INTEGER PRIMARY KEY, v TEXT)")
#> [1] 0
id <- brass_insert("t", list(v = "a"))
brass_query("SELECT * FROM t WHERE id = ?", list(id))
#>   id v
#> 1  1 a
brass_close()
```
