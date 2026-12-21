# Create the audit table if it does not exist

Creates the table with a `clinic_id` column and an index on
`(clinic_id, timestamp)`. On an existing table without `clinic_id` (made
by an older BrassDB, or the CAIMS `audit_log`), adds the column; older
rows keep it empty, and a sealed hash chain (see
[`brass_audit_chain_setup()`](https://brassbe1982.github.io/BrassDB/reference/brass_audit_chain_setup.md))
still verifies, because an empty `clinic_id` is left out of the hash.

## Usage

``` r
brass_audit_setup(pool = "default")
```

## Arguments

- pool:

  Pool name.

## Value

`TRUE` invisibly.

## Examples

``` r
brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
brass_audit_setup()
brass_close()
```
