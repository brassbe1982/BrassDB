# Exports as background jobs

A user asks for "all invoices of 2027 as Excel"; the app should not
freeze while that runs. `brass_export()` queues a job and returns at
once. The job worker, with `brass_export_handler()` among its handlers,
runs the query on the report workload pool (falling back to the main
pool), writes the file and saves it in the document store, where
[`brass_document_get()`](https://brassbe1982.github.io/BrassDB/reference/brass_document_put.md)
serves it like any other document, with the same clinic scoping, access
rule and checksum. The job's result holds the document id.

## Usage

``` r
brass_export(
  sql,
  params = NULL,
  format = c("csv", "xlsx", "parquet"),
  name = "export",
  engine = c("database", "analytics"),
  pool = "default"
)

brass_export_handler(store = NULL, max_rows = 1e+06, pool = "default")

brass_export_result(id, pool = "default")
```

## Arguments

- sql, params:

  The query.

- format:

  `"csv"`, `"xlsx"` or `"parquet"`.

- name:

  File name shown to the user, without extension.

- engine:

  `"database"` (the report pool) or `"analytics"` (DuckDB extracts
  through
  [`brass_analytics()`](https://brassbe1982.github.io/BrassDB/reference/brass_analytics_setup.md)).

- pool:

  Pool name.

- store:

  Document store folder (default: the store's usual setting).

- max_rows:

  Refuse exports larger than this.

- id:

  Job id from `brass_export()`.

## Value

`brass_export()`: the job id.

`brass_export_handler()`: a job handler.

`brass_export_result()`: a list with `status` and, once done,
`document_id`, `rows`, `bytes` and `file`.

## Details

The job runs as the user who asked and, on PostgreSQL, in their clinic
(see
[`brass_job_worker()`](https://brassbe1982.github.io/BrassDB/reference/brass_job_worker.md)),
so an export never holds rows they could not see on screen.

Formats: `"csv"` (UTF-8 with a byte order mark, so Excel shows accents;
a text cell that starts with `=`, `+`, `-` or `@` gets a `'` in front so
a spreadsheet does not run it as a formula), `"xlsx"` (needs the writexl
package), `"parquet"` (needs duckdb; for analysis in R, Python or
DuckDB).

## Examples

``` r
if (requireNamespace("writexl", quietly = TRUE)) {
  brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
  brass_job_setup(); brass_document_setup()
  brass_execute("CREATE TABLE invoices (id INTEGER PRIMARY KEY, total REAL)")
  brass_execute("INSERT INTO invoices (total) VALUES (1000), (2500)")
  job <- brass_export("SELECT * FROM invoices", format = "xlsx", name = "invoices")
  options(brassdb.document_root = tempfile("store"))
  brass_job_worker(list(brass_export = brass_export_handler()), idle_exit = 0)
  brass_export_result(job)
  brass_close()
}
```
