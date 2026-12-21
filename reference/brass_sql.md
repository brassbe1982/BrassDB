# SQL fragments that differ between engines

Small helpers that return the right SQL text for the pool's engine. They
cover the SQLite idioms the CAIMS inventory found most often:
`datetime('now')`, `date(...)`, `strftime('%Y-%m', ...)`, date
arithmetic, `AUTOINCREMENT`, 0/1 flags and `INSERT OR REPLACE` /
`INSERT OR IGNORE`.

## Usage

``` r
brass_sql_now(pool = "default")

brass_sql_today(pool = "default")

brass_sql_date(expr, pool = "default")

brass_sql_date_add(
  expr,
  n,
  unit = c("day", "month", "year", "hour", "minute"),
  pool = "default"
)

brass_sql_period(expr, format = c("month", "year", "day"), pool = "default")

brass_sql_bool(value, pool = "default")

brass_sql_identity(pool = "default")
```

## Arguments

- pool:

  Pool name.

- expr:

  An SQL expression, such as a column name.

- n, unit:

  An amount and a unit (`"day"`, `"month"`, `"year"`, `"hour"`,
  `"minute"`).

- format:

  `"year"`, `"month"` (`YYYY-MM`) or `"day"` (`YYYY-MM-DD`).

- value:

  `TRUE` or `FALSE`.

## Value

A character string of SQL.

## Examples

``` r
brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
brass_sql_now()
#> [1] "datetime('now')"
brass_sql_date("arrival_time")
#> [1] "date(arrival_time)"
brass_sql_period("entry_date", "month")
#> [1] "strftime('%Y-%m', entry_date)"
brass_close()
```
