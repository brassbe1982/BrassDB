# Clinic scoping

One database serves one customer; each of the customer's sites (clinics)
has a `clinic_id`. On PostgreSQL,
[`brass_clinic_scope()`](https://brassbe1982.github.io/BrassDB/reference/brass_clinic_scope.md)
adds the column to a table and a row-level security policy, so a login
that does not own the table only sees, inserts and changes the rows of
the current clinic. The current clinic is the setting `brass.clinic_id`:
the pool sets it on every connection from `brass_config(clinic_id = )`,
and `brass_with_clinic()` changes it for one transaction.

## Usage

``` r
brass_with_clinic(clinic_id, code, pool = "default")

brass_clinic_id(pool = "default")
```

## Arguments

- clinic_id:

  The clinic, a positive whole number.

- code:

  A function with no arguments, or one taking the connection. It runs in
  a transaction
  ([`brass_transaction()`](https://brassbe1982.github.io/BrassDB/reference/brass_transaction.md));
  inside an open transaction it runs in a savepoint and the previous
  clinic is restored afterwards.

- pool:

  Pool name.

## Value

`brass_with_clinic()`: the value of `code`.

`brass_clinic_id()`: the current clinic of the pool, or `NA` when none
is set.

## Details

Scoping fails closed: a connection with no clinic set sees no scoped
rows, and an insert without a clinic is refused (`clinic_id` is
`NOT NULL` and its default is the current clinic).

Table owners and superusers bypass row-level security, as PostgreSQL
intends: migrations and backups run as the owner. Apps must connect with
a login that does not own the tables (CAIMS: `caims_app`).

SQLite has no row-level security. There
[`brass_clinic_scope()`](https://brassbe1982.github.io/BrassDB/reference/brass_clinic_scope.md)
adds the column only, and the app must filter by `brass_clinic_id()`
itself.

## Examples

``` r
brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db"), clinic_id = 1))
brass_clinic_id()
#> [1] 1
brass_with_clinic(2, function() brass_clinic_id())
#> [1] 2
brass_close()
```
