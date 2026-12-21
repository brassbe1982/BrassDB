# Migration status

Migration status

## Usage

``` r
brass_migration_status(dir, pool = "default")
```

## Arguments

- dir:

  Folder holding the migration files.

- pool:

  Pool name.

## Value

A data frame with one row per migration file and per registry row
without a file (for example CAIMS history), and a `state` of `applied`,
`pending`, `changed` or `recorded_only`.

## Examples

``` r
dir <- file.path(tempdir(), "status-example")
dir.create(dir, showWarnings = FALSE)
writeLines("CREATE TABLE notes (id INTEGER PRIMARY KEY, body TEXT)",
           file.path(dir, "0001_notes.sql"))
brass_pool(brass_config("sqlite", path = tempfile(fileext = ".db")))
brass_migration_status(dir)
#>          key           file   state applied_at
#> 1 0001_notes 0001_notes.sql pending       <NA>
brass_migrate(dir)
#>          key           file
#> 1 0001_notes 0001_notes.sql
#>                                                           checksum
#> 1 fb07cbc12af91989afe17460f0145dcdb9a7d2693d146c8ce740de579b05be79
brass_migration_status(dir)
#>          key           file   state          applied_at
#> 1 0001_notes 0001_notes.sql applied 2026-12-21 20:21:41
brass_close()
```
