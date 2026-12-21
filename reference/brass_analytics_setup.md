# Analytics on DuckDB, kept away from transactional work

Dashboards and management reports scan and aggregate many rows. Run on
the transactional PostgreSQL, they compete with payments for CPU and
connections. `brass_analytics()` runs them on DuckDB instead, inside the
R process, over Parquet extracts of the PostgreSQL tables, so nothing
extra runs on the server and nothing needs the internet.

## Usage

``` r
brass_analytics_setup(
  dir = Sys.getenv("BRASSDB_ANALYTICS_DIR"),
  tables,
  threads = 2L,
  memory_limit = "1GB"
)

brass_analytics_refresh(
  only = NULL,
  full = FALSE,
  chunk = 50000L,
  pool = "default"
)

brass_analytics(
  sql,
  params = NULL,
  all_clinics = FALSE,
  fallback = TRUE,
  cache = TRUE,
  pool = "default"
)

brass_analytics_freshness()

brass_analytics_check(keys = TRUE, pool = "default")

brass_analytics_handler(pool = "default")
```

## Arguments

- dir:

  Folder of the Parquet extracts, shared by the app processes and the
  worker that refreshes them. Defaults to `BRASSDB_ANALYTICS_DIR`, which
  packs made by
  [`brass_pack()`](https://brassbe1982.github.io/BrassDB/reference/brass_pack.md)
  set to a shared volume.

- tables:

  Character vector of table names, or a named list whose elements are
  `NULL` (full refresh) or `list(key = "id", updated = "updated_at")`
  (incremental refresh; add `deletes = FALSE` when rows are never
  deleted).

- threads, memory_limit:

  DuckDB limits per R process. Keep `threads` x app processes at or
  below the server's cores minus what PostgreSQL needs.

- only:

  Refresh these tables only (default: all).

- full:

  `TRUE` forces a full refresh of incremental tables.

- chunk:

  Rows read from the database per round trip.

- pool:

  Pool to read from: a login that sees every clinic.

- sql, params:

  Query and parameters (`?` placeholders).

- all_clinics:

  `TRUE` to see every clinic's rows (consolidated reports).

- fallback:

  Run on PostgreSQL's report pool when DuckDB cannot answer.

- cache:

  Reuse the result of the same query and parameters until an extract
  changes, so a dashboard opened by many users costs one query per
  refresh. Results are kept per R process, at most 200 of them.

- keys:

  Also compare keys of incremental tables (reads the key column of the
  table and of the extract).

## Value

`brass_analytics_setup()`: the settings, invisibly.

`brass_analytics_refresh()`: one row per table with `rows`, `changed`
(rows read), `deleted` (rows dropped because they are gone from the
database), `mode` and `seconds`.

`brass_analytics()`: a data frame, with attribute `engine` (`"duckdb"`
or the pool's engine).

`brass_analytics_freshness()`: one row per table with `rows`,
`refreshed_at` and `age_s`.

`brass_analytics_check()`: one row per table with `source_rows`,
`extract_rows`, `missing` (rows in the database, older than the last
refresh, that the extract lacks), `extra` (extract rows whose key is
gone from the database), `status` (`"ok"`, `"stale"`, `"differs"` or
`"no extract"`) and `detail`. Rows added since the last refresh make the
status `"stale"`, which the next refresh clears.

`brass_analytics_handler()`: a handler for
[`brass_outbox_dispatch()`](https://brassbe1982.github.io/BrassDB/reference/brass_emit.md)
or
[`brass_job_worker()`](https://brassbe1982.github.io/BrassDB/reference/brass_job_worker.md)
that refreshes the tables named in the event's payload
(`list(tables = ...)`), or all of them.

## Details

- `brass_analytics_setup()` names the extract folder, the tables, and
  the DuckDB limits (threads and memory per R process).

- `brass_analytics_refresh()` writes the extracts, one Parquet file per
  table, replaced atomically so readers never see half a file. Run it
  from the job worker or an outbox handler, through a login that sees
  every clinic (the report login). A table with a `key` and an `updated`
  column is refreshed incrementally: only rows changed since the last
  refresh are read from PostgreSQL. Rows deleted from the database are
  then dropped from the extract too: the refresh reads the key column
  alone (a few megabytes for a million rows) and removes keys that are
  gone. Give `deletes = FALSE` for an append-only table to skip that
  read.

- `brass_analytics_check()` compares each extract with its table (row
  counts, and for incremental tables the keys) and says what differs.
  [`brass_doctor()`](https://brassbe1982.github.io/BrassDB/reference/brass_doctor.md)
  runs the count part.

- `brass_analytics()` runs a query. Tables with an extract are views
  over their Parquet files. When a table has a `clinic_id` column and
  the pool has a clinic, the view shows that clinic's rows only, as
  row-level security does on PostgreSQL; `all_clinics = TRUE` is for
  consolidated reports. If DuckDB is not installed, analytics is not set
  up, or a table has no extract, the query runs on PostgreSQL through
  the `report` workload pool (see
  [`brass_workload_pools()`](https://brassbe1982.github.io/BrassDB/reference/brass_workload_pools.md))
  when `fallback = TRUE`.

- `brass_analytics_freshness()` says how old each extract is, to show
  "data as of 10:42" beside a dashboard.

Write analytics SQL that both engines accept (standard SQL, `?`
placeholders); DuckDB follows PostgreSQL's dialect closely.

## Examples

``` r
if (requireNamespace("duckdb", quietly = TRUE)) {
  brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
  brass_execute("CREATE TABLE sales (id INTEGER PRIMARY KEY, day TEXT, amount REAL)")
  brass_execute("INSERT INTO sales (day, amount) VALUES ('2027-01-01', 10), ('2027-01-01', 5)")
  brass_analytics_setup(tempfile("extracts"), tables = "sales")
  brass_analytics_refresh()
  brass_analytics("SELECT day, SUM(amount) AS total FROM sales GROUP BY day")
  brass_close()
}
```
