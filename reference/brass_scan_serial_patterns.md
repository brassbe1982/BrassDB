# Find code that relies on one writer at a time

Before an app moves from `write_lock = "database"` to `"none"`, every
place that reads a value and then writes from it must take a
[`brass_lock()`](https://brassbe1982.github.io/BrassDB/reference/brass_lock.md)
or use
[`brass_next_number()`](https://brassbe1982.github.io/BrassDB/reference/brass_next_number.md).
This scan lists the usual suspects in R and SQL files: `MAX(...) + 1`
numbering, `COUNT(*) + 1`, `last_insert_rowid()`, and balances read then
written (`SELECT ... balance` followed by `UPDATE ... balance`). It is a
reading list, not a proof: review each hit.

## Usage

``` r
brass_scan_serial_patterns(dir, pattern = "\\.(R|r|sql)$")
```

## Arguments

- dir:

  Folder to scan, recursively.

- pattern:

  File name pattern.

## Value

A data frame with `file`, `line`, `kind` and `code`.

## Examples

``` r
dir <- file.path(tempdir(), "scan-example")
dir.create(dir, showWarnings = FALSE)
writeLines('n <- DBI::dbGetQuery(con, "SELECT MAX(number) + 1 FROM invoices")',
           file.path(dir, "invoices.R"))
brass_scan_serial_patterns(dir)
#>                                      file line         kind
#> 1 /tmp/Rtmpn21d60/scan-example/invoices.R    1 max_plus_one
#>                                                                code
#> 1 n <- DBI::dbGetQuery(con, "SELECT MAX(number) + 1 FROM invoices")
```
