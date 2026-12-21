# Run parameterised SQL

`brass_query()` returns rows as a data frame; `brass_execute()` returns
the number of rows affected. Values always travel as parameters, never
inside the SQL text. Write placeholders as `?` on every engine: BrassDB
rewrites them to `$1, $2, ...` for PostgreSQL.

## Usage

``` r
brass_query(sql, params = NULL, pool = "default")

brass_execute(sql, params = NULL, pool = "default")
```

## Arguments

- sql:

  SQL text with `?` placeholders.

- params:

  A list or vector of values, one per placeholder.

- pool:

  Pool name.

## Value

`brass_query()`: a data frame. `brass_execute()`: an integer row count.

## Details

Outside a transaction, a statement that fails with a busy, deadlock or
serialization error is retried up to `max_retries` times. Inside
[`brass_transaction()`](https://brassbe1982.github.io/BrassDB/reference/brass_transaction.md)
the error goes to the transaction, which retries as a whole.

## Examples

``` r
brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
brass_execute("CREATE TABLE t (id INTEGER PRIMARY KEY, v TEXT)")
#> [1] 0
brass_execute("INSERT INTO t (v) VALUES (?)", list("a"))
#> [1] 1
brass_query("SELECT * FROM t WHERE v = ?", list("a"))
#>   id v
#> 1  1 a
brass_close()
```
