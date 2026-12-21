# Checksum of a table's values

An MD5 over every row, independent of row order and of how each engine
stores a value: numbers are compared to 6 decimals, flags as 0/1, times
in UTC to the millisecond, dates as `YYYY-MM-DD`, empty date strings as
NULL.

## Usage

``` r
brass_table_checksum(table, pool = "default", columns = NULL)
```

## Arguments

- table:

  Table name.

- pool:

  Pool name.

- columns:

  Optional column map from
  [`brass_translate_schema()`](https://brassbe1982.github.io/BrassDB/reference/brass_translate_schema.md)
  (`columns` element rows for this table), so both engines are read with
  the same types.

## Value

A string: the MD5 hex digest.

## Examples

``` r
brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
brass_execute("CREATE TABLE t (id INTEGER PRIMARY KEY, v TEXT)")
#> [1] 0
brass_execute("INSERT INTO t (v) VALUES ('a'), ('b')")
#> [1] 2
brass_table_checksum("t")
#> [1] "50431ca2a444db7fddc32dcb7896ea87"
brass_close()
```
