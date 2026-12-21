# Clinic scoping for BrassDB's own tables

`brass_documents`, `brass_jobs` and `brass_outbox` carry a `clinic_id`
column from their setup, filled from the current clinic.
`brass_core_scope()` adds row-level security to them on PostgreSQL, so a
login that does not own the tables sees and changes only the documents,
jobs and events of its clinic. Run it as the owner, from a migration,
after the three setup functions. Running it again changes nothing. On
SQLite it does nothing.

## Usage

``` r
brass_core_scope(
  tables = c("brass_documents", "brass_jobs", "brass_outbox"),
  pool = "default"
)

brass_with_all_clinics(code, pool = "default")
```

## Arguments

- tables:

  Which of BrassDB's tables to scope. Tables that do not exist are
  skipped.

- pool:

  Pool name.

- code:

  A function with no arguments, or one taking the connection. It runs in
  a transaction
  ([`brass_transaction()`](https://brassbe1982.github.io/BrassDB/reference/brass_transaction.md)).

## Value

`brass_core_scope()`: the tables scoped, invisibly.
`brass_with_all_clinics()`: the value of `code`.

## Details

The policy differs from
[`brass_clinic_scope()`](https://brassbe1982.github.io/BrassDB/reference/brass_clinic_scope.md)
in two ways:

- Rows with no clinic stay possible. A connection with no clinic set
  sees and writes only those rows (system jobs and events).

- Service code can work across clinics for one transaction with
  `brass_with_all_clinics()`. BrassDB's own workers use it to claim jobs
  and events of every clinic (each handler then runs in the clinic of
  its job or event), to check the document store, and to count the
  documents that share a file before it is removed.

`brass_with_all_clinics()` is for workers and operator screens, never
for code that serves one user's request. Like the clinic itself it is a
connection setting: row-level security here guards against mistakes in
application code, not against a person who can run their own SQL with
the app login.

## Examples

``` r
brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
brass_job_setup()
brass_core_scope()
brass_with_all_clinics(function() brass_query("SELECT COUNT(*) AS n FROM brass_jobs"))
#>   n
#> 1 0
brass_close()
```
