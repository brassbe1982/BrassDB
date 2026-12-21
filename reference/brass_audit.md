# Write an audit row in the current transaction

Inside
[`brass_transaction()`](https://brassbe1982.github.io/BrassDB/reference/brass_transaction.md)
the row is written on the transaction's connection, so it commits or
rolls back with the change it describes. Errors are never discarded: a
failed audit write fails the transaction.

## Usage

``` r
brass_audit(
  action,
  module,
  record_id = NULL,
  record_type = NULL,
  old_value = NULL,
  new_value = NULL,
  success = TRUE,
  require_transaction = FALSE,
  pool = "default"
)
```

## Arguments

- action:

  What happened, such as `"payment_recorded"`.

- module:

  Application area, such as `"caisse"`.

- record_id, record_type:

  The record changed.

- old_value, new_value:

  Text describing the change. A named list is written as
  `key=value; key=value`.

- success:

  Whether the action succeeded.

- require_transaction:

  If `TRUE`, raise an error when no transaction is open.

- pool:

  Pool name.

## Value

The number of rows written (1), invisibly.

## Details

The target table is `audit_table` from
[`brass_config()`](https://brassbe1982.github.io/BrassDB/reference/brass_config.md).
Its columns are those of the CAIMS `audit_log` table, so an existing
CAIMS database can use `audit_table = "audit_log"`.
[`brass_audit_setup()`](https://brassbe1982.github.io/BrassDB/reference/brass_audit_setup.md)
creates the table when it does not exist. When the table has a
`clinic_id` column (tables made or upgraded by
[`brass_audit_setup()`](https://brassbe1982.github.io/BrassDB/reference/brass_audit_setup.md)
from 0.12.0 have one), each row records the pool's clinic, so a site's
audit trail can be read on its own.

## Examples

``` r
brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
brass_audit_setup()
brass_with_actor("demo", function() brass_audit("report_viewed", "reports"))
brass_query("SELECT action, module, username FROM brass_audit_log")
#>          action  module username
#> 1 report_viewed reports     demo
brass_close()
```
