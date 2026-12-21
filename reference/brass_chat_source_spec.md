# The governed data source behind brass_chat()

`brass_chat_source_spec()` collects the rules (pool, engine, tables,
privacy, limits, role, hooks) and `brass_chat_source()` returns a
'querychat' `DataSource` for one table under those rules.
[`brass_chat()`](https://brassbe1982.github.io/BrassDB/reference/brass_chat.md)
calls both; use them directly to add a BrassDB table to a `QueryChat`
object you build yourself
(`qc$add_table(brass_chat_source("visits", spec), "visits")`).

## Usage

``` r
brass_chat_source_spec(
  tables,
  pool = "default",
  engine = c("auto", "database", "analytics"),
  privacy = TRUE,
  max_rows = 10000L,
  timeout_ms = 15000L,
  role = NULL,
  workload = "report",
  log = TRUE,
  audit = TRUE,
  hide_columns = NULL,
  before_execute = NULL,
  after_execute = NULL,
  clinic_id = NULL
)

brass_chat_source(table, spec)
```

## Arguments

- tables:

  Character vector of the tables (or views) the assistant may read.
  Required: there is no "all tables" default.

- pool:

  BrassDB pool name.

- engine:

  `"auto"` (DuckDB extracts when
  [`brass_analytics_setup()`](https://brassbe1982.github.io/BrassDB/reference/brass_analytics_setup.md)
  has an extract for every table, else the database), `"database"` or
  `"analytics"`.

- privacy:

  `TRUE` keeps every row away from the model (see above).

- max_rows:

  Most rows a statement returns; the rest are dropped and the result
  carries `attr(, "truncated") = TRUE`.

- timeout_ms:

  Statement timeout on PostgreSQL.

- role:

  PostgreSQL role the statements run under (`SET LOCAL ROLE`). Default:
  `BRASSDB_CHAT_ROLE`, then the role
  [`brass_chat_setup()`](https://brassbe1982.github.io/BrassDB/reference/brass_chat_setup.md)
  recorded for this pool.

- workload:

  Workload pool used when it exists.

- log, audit:

  Write each statement to `brass_chat_log` / the audit table.

- hide_columns:

  Named list: for each table, columns the assistant must not see or
  return, such as `list(visits = "patient")`. The table is replaced, for
  the length of each statement, by a view without them (PostgreSQL: a
  temporary `security_invoker` view, so grants and row-level security
  still apply).

- before_execute, after_execute:

  Optional functions called with a list (`sql`, `kind`, `table`,
  `context`, and after execution `rows`, `ms`, `status`, `message`).
  `before_execute` may stop the statement by raising an error;
  BrassDB.enterprise uses these for permissions and limits.

- clinic_id:

  The signed-in user's clinic. Default: the pool's clinic.

- table:

  One of `spec$tables`.

- spec:

  The object returned by `brass_chat_source_spec()`.

## Value

`brass_chat_source_spec()`: an environment of settings.
`brass_chat_source()`: an R6 object inheriting from
[`querychat::DataSource`](https://posit-dev.github.io/querychat/reference/DataSource.html).

## Examples

``` r
brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
brass_execute("CREATE TABLE visits (id INTEGER PRIMARY KEY, day TEXT, fee REAL)")
#> [1] 0
spec <- brass_chat_source_spec("visits", hide_columns = list(visits = "fee"))
spec$tables
#> [1] "visits"
if (requireNamespace("querychat", quietly = TRUE)) {
  src <- brass_chat_source("visits", spec)
}
brass_close()
```
